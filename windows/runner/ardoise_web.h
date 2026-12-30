#ifndef RUNNER_ARDOISE_WEB_H_
#define RUNNER_ARDOISE_WEB_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

#include <memory>

// The two web pages of the app, both WebView2:
//  - the board, laid over the Flutter view, on the channel `ardoise/web`
//    (see lib/atlas/prof/ardoise_window.dart);
//  - the same page in a window nobody sees, where the teacher's scripts are
//    rehearsed, on the channel `ardoise/coulisse`
//    (see lib/atlas/harness/hidden_page.dart).
class ArdoiseWeb {
 public:
  // `window` holds the Flutter `view`.
  ArdoiseWeb(flutter::BinaryMessenger* messenger, HWND window, HWND view);
  ~ArdoiseWeb();

  // The window moved: what floats over the pages has to follow.
  void Moved();

 private:
  struct Pages;
  std::shared_ptr<Pages> pages_;
};

#endif  // RUNNER_ARDOISE_WEB_H_
