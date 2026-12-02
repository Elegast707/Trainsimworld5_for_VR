// TSW5 VR Hands - HTTP bridge (UEVR C++ plugin). Prototype skeleton, UNTESTED.
//
// The Lua script (uevr/scripts/tsw_hands.lua) cannot make HTTP requests, so it
// calls uevr.api:dispatch_custom_event(name, data). UEVR delivers that here in
// on_custom_event. We forward it to Train Sim World's own HTTP API:
//
//   PATCH http://127.0.0.1:31270/set/CurrentDrivableActor/<Control>.InputValue?Value=<v>
//   header  DTGCommKey: <key from CommAPIKey.txt>
//
// The game must be started with -HTTPAPI (the launcher does this).
//
// Requests run on a worker thread. While a lever is moving we only keep the
// newest value per control, so a slow request never builds a queue.

#include <windows.h>
#include <winhttp.h>
#include <shlobj.h>

#include <atomic>
#include <condition_variable>
#include <fstream>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "uevr/Plugin.hpp"

#pragma comment(lib, "winhttp.lib")

namespace {

constexpr INTERNET_PORT kApiPort = 31270;

std::wstring widen(const std::string& s) {
    if (s.empty()) return {};
    int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), nullptr, 0);
    std::wstring out(n, L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), out.data(), n);
    return out;
}

// Documents\My Games\TrainSimWorld5\Saved\Config\CommAPIKey.txt
// (path from the ThirdRails unofficial API documentation; verify on a real install)
std::wstring read_api_key() {
    PWSTR docs = nullptr;
    if (FAILED(SHGetKnownFolderPath(FOLDERID_Documents, 0, nullptr, &docs))) return {};
    std::wstring path = std::wstring(docs) + L"\\My Games\\TrainSimWorld5\\Saved\\Config\\CommAPIKey.txt";
    CoTaskMemFree(docs);

    std::ifstream f(path);
    std::string key;
    std::getline(f, key);
    while (!key.empty() && (key.back() == '\r' || key.back() == '\n' || key.back() == ' ')) key.pop_back();
    return widen(key);
}

// %APPDATA%\UnrealVRMod\<game exe name>\tsw_hands_log.txt, the same folder
// UEVR uses for this game's profile.
std::wstring log_file_path() {
    PWSTR roaming = nullptr;
    if (FAILED(SHGetKnownFolderPath(FOLDERID_RoamingAppData, 0, nullptr, &roaming))) return {};
    std::wstring base{roaming};
    CoTaskMemFree(roaming);

    wchar_t exe[MAX_PATH]{};
    GetModuleFileNameW(nullptr, exe, MAX_PATH);
    std::wstring name{exe};
    name = name.substr(name.find_last_of(L"\\/") + 1);
    if (auto dot = name.rfind(L'.'); dot != std::wstring::npos) name = name.substr(0, dot);
    return base + L"\\UnrealVRMod\\" + name + L"\\tsw_hands_log.txt";
}

} // namespace

class TswBridge final : public uevr::Plugin {
public:
    void on_initialize() override {
        m_log_path = log_file_path();
        write_log("[tsw_bridge] loaded");
        m_key = read_api_key();
        m_session = WinHttpOpen(L"TSW5-VR-Hands/0.1", WINHTTP_ACCESS_TYPE_NO_PROXY,
                                WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
        if (m_session) m_connect = WinHttpConnect(m_session, L"127.0.0.1", kApiPort, 0);
        m_worker = std::thread([this] { worker(); });

        write_log(m_key.empty() ? "[tsw_bridge] TSW API key NOT FOUND (start TSW5 once with -HTTPAPI)"
                                : "[tsw_bridge] TSW API key loaded");
    }

    ~TswBridge() override {
        m_stop = true;
        m_cv.notify_all();
        if (m_worker.joinable()) m_worker.join();
        if (m_connect) WinHttpCloseHandle(m_connect);
        if (m_session) WinHttpCloseHandle(m_session);
    }

    // data is "<ControlName>=<value>"
    void on_custom_event(const char* event_name, const char* event_data) override {
        if (event_name == nullptr || event_data == nullptr) return;

        std::string name{event_name};
        if (name == "tsw_log") { write_log(event_data); return; }
        if (name == "tsw_api_get") {
            // e.g. "/list/CurrentDrivableActor": lists the train's controls by
            // the names TSW's API uses. The answer goes to the log.
            { std::lock_guard lock{m_mutex}; m_gets.push_back(event_data); }
            m_cv.notify_one();
            return;
        }

        std::string field;
        if (name == "tsw_set_input") field = "InputValue";
        else if (name == "tsw_set_interacting") field = "Interacting";
        else return;

        std::string data{event_data};
        auto eq = data.find('=');
        if (eq == std::string::npos) return;

        // TODO(discover): control names like "Reverser(IrregularLever)" contain
        // parentheses; check whether the API needs them URL-encoded.
        std::string path = "/set/CurrentDrivableActor/" + data.substr(0, eq) + "." + field +
                           "?Value=" + data.substr(eq + 1);
        {
            std::lock_guard lock{m_mutex};
            m_pending[data.substr(0, eq) + "." + field] = path; // newest value wins
        }
        m_cv.notify_one();
    }

private:
    // Writes one line to tsw_hands_log.txt and to UEVR's own log.txt. The Lua
    // script logs through here, because UEVR's Lua may not have file access.
    void write_log(const std::string& line) {
        uevr::API::get()->log_info("%s", line.c_str());
        if (m_log_path.empty()) return;
        std::lock_guard lock{m_log_mutex};
        std::ofstream f(m_log_path, std::ios::app);
        if (!f) return;
        SYSTEMTIME t; GetLocalTime(&t);
        char ts[16];
        snprintf(ts, sizeof(ts), "%02d:%02d:%02d ", t.wHour, t.wMinute, t.wSecond);
        f << ts << line << "\n";
    }

    void worker() {
        std::vector<std::string> gets;
        while (!m_stop) {
            std::map<std::string, std::string> batch;
            {
                std::unique_lock lock{m_mutex};
                m_cv.wait(lock, [this] { return m_stop || !m_pending.empty() || !m_gets.empty(); });
                batch.swap(m_pending);
                gets.swap(m_gets);
            }
            for (auto& [_, path] : batch) send_patch(path);
            for (auto& path : gets) send_get_and_log(path);
            gets.clear();
        }
    }

    // GET a path from TSW's API and write the answer to the log, split into
    // lines of at most 400 characters so the log stays readable.
    void send_get_and_log(const std::string& path) {
        if (!m_connect) { write_log("[tsw_bridge] API not reachable"); return; }
        HINTERNET req = WinHttpOpenRequest(m_connect, L"GET", widen(path).c_str(), nullptr,
                                           WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES, 0);
        if (!req) return;
        std::wstring headers = L"DTGCommKey: " + m_key + L"\r\n";
        std::string body;
        DWORD status = 0, size = sizeof(status);
        if (WinHttpSendRequest(req, headers.c_str(), (DWORD)-1L, WINHTTP_NO_REQUEST_DATA, 0, 0, 0) &&
            WinHttpReceiveResponse(req, nullptr)) {
            WinHttpQueryHeaders(req, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                                WINHTTP_HEADER_NAME_BY_INDEX, &status, &size, WINHTTP_NO_HEADER_INDEX);
            DWORD avail = 0;
            while (WinHttpQueryDataAvailable(req, &avail) && avail > 0 && body.size() < 200000) {
                std::string chunk(avail, '\0');
                DWORD read = 0;
                if (!WinHttpReadData(req, chunk.data(), avail, &read) || read == 0) break;
                body.append(chunk.data(), read);
            }
        } else {
            write_log("[tsw_bridge] GET " + path + " failed (is the game started with -HTTPAPI?)");
        }
        WinHttpCloseHandle(req);
        write_log("[tsw_bridge] GET " + path + " -> HTTP " + std::to_string(status) + ", " +
                  std::to_string(body.size()) + " bytes");
        for (size_t i = 0; i < body.size(); i += 400) write_log("[tsw_api] " + body.substr(i, 400));
    }

    void send_patch(const std::string& path) {
        if (!m_connect) return;
        HINTERNET req = WinHttpOpenRequest(m_connect, L"PATCH", widen(path).c_str(), nullptr,
                                           WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES, 0);
        if (!req) return;
        std::wstring headers = L"DTGCommKey: " + m_key + L"\r\nContent-Type: application/json\r\n";
        if (WinHttpSendRequest(req, headers.c_str(), (DWORD)-1L, WINHTTP_NO_REQUEST_DATA, 0, 0, 0)) {
            WinHttpReceiveResponse(req, nullptr);
        }
        WinHttpCloseHandle(req);
    }

    std::wstring m_key;
    std::wstring m_log_path;
    std::mutex m_log_mutex;
    HINTERNET m_session{nullptr};
    HINTERNET m_connect{nullptr};

    std::thread m_worker;
    std::mutex m_mutex;
    std::condition_variable m_cv;
    std::map<std::string, std::string> m_pending;
    std::vector<std::string> m_gets;
    std::atomic<bool> m_stop{false};
};

std::unique_ptr<TswBridge> g_plugin{new TswBridge()};
