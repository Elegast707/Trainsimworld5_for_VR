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

} // namespace

class TswBridge final : public uevr::Plugin {
public:
    void on_initialize() override {
        m_key = read_api_key();
        m_session = WinHttpOpen(L"TSW5-VR-Hands/0.1", WINHTTP_ACCESS_TYPE_NO_PROXY,
                                WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
        if (m_session) m_connect = WinHttpConnect(m_session, L"127.0.0.1", kApiPort, 0);
        m_worker = std::thread([this] { worker(); });

        uevr::API::get()->log_info("[tsw_bridge] initialized, api key %s",
                                   m_key.empty() ? "NOT FOUND (start TSW5 once with -HTTPAPI)" : "loaded");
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
    void worker() {
        while (!m_stop) {
            std::map<std::string, std::string> batch;
            {
                std::unique_lock lock{m_mutex};
                m_cv.wait(lock, [this] { return m_stop || !m_pending.empty(); });
                batch.swap(m_pending);
            }
            for (auto& [_, path] : batch) send_patch(path);
        }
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
    HINTERNET m_session{nullptr};
    HINTERNET m_connect{nullptr};

    std::thread m_worker;
    std::mutex m_mutex;
    std::condition_variable m_cv;
    std::map<std::string, std::string> m_pending;
    std::atomic<bool> m_stop{false};
};

std::unique_ptr<TswBridge> g_plugin{new TswBridge()};
