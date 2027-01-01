// Receives candidate updates from the Python input-method layer.
//
// This is a channel of our own, deliberately separate from PIME's transport.
// PIME's DLL-to-Python pipe is a strict request/response exchange with sequence
// validation that tears the connection down on any unexpected message, so the
// candidate mirror must never share it.

#ifndef FASTBOPOMOFO_PIPE_SERVER_H
#define FASTBOPOMOFO_PIPE_SERVER_H

#ifndef NOMINMAX
#define NOMINMAX
#endif

#include <windows.h>

#include <atomic>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace FastBopomofo {

// Posted to the UI thread whenever a newer update is available.
const UINT WM_CANDIDATE_UPDATE = WM_APP + 1;

struct CandidateUpdate {
    bool show = false;
    int selection = 0;
    std::vector<std::wstring> items;
    // An autocomplete hint instead of a candidate page: one line of text that
    // Tab would append. Drawn in the candidate window's own chrome.
    bool hint = false;
    std::wstring hintText;
};

class PipeServer {
public:
    PipeServer();
    ~PipeServer();

    bool start(const std::wstring& pipeName, HWND target);
    void stop();

    // Takes the most recent update. Bursts coalesce: only the newest state is
    // kept, because intermediate keystrokes have no value once superseded.
    bool takeLatest(CandidateUpdate& update);

private:
    void run(std::wstring pipeName, HWND target);
    void handleLine(const std::string& line, HWND target);

    std::thread worker_;
    std::mutex mutex_;
    std::mutex pipeMutex_;
    CandidateUpdate latest_;
    bool hasUpdate_;
    std::atomic<bool> stopping_;
    HANDLE pipe_;
};

} // namespace FastBopomofo

#endif
