#include "ardoise_web.h"

#include <WebView2.h>
#include <WebView2EnvironmentOptions.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <objbase.h>
#include <shellapi.h>
#include <shlobj.h>
#include <wincrypt.h>
#include <wrl.h>

#include <functional>
#include <map>
#include <string>
#include <vector>

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using Call = flutter::MethodCall<EncodableValue>;
using Channel = flutter::MethodChannel<EncodableValue>;
using Result = std::shared_ptr<flutter::MethodResult<EncodableValue>>;

constexpr wchar_t kClass[] = L"ARDOISE_WEB";

std::wstring Wide(const std::string& text) {
  const int size = MultiByteToWideChar(
      CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
  std::wstring wide(size, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                      wide.data(), size);
  return wide;
}

std::string Utf8(const std::wstring& wide) {
  const int size = WideCharToMultiByte(CP_UTF8, 0, wide.data(),
                                       static_cast<int>(wide.size()), nullptr,
                                       0, nullptr, nullptr);
  std::string text(size, '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()),
                      text.data(), size, nullptr, nullptr);
  return text;
}

// Takes a string that WebView2 allocated.
std::wstring Taken(LPWSTR text) {
  std::wstring copy = text == nullptr ? L"" : text;
  CoTaskMemFree(text);
  return copy;
}

const EncodableValue* Find(const Call& call, const char* key) {
  const auto* map = std::get_if<EncodableMap>(call.arguments());
  if (map == nullptr) return nullptr;
  const auto found = map->find(EncodableValue(key));
  return found == map->end() ? nullptr : &found->second;
}

std::string Text(const Call& call, const char* key) {
  const auto* value = Find(call, key);
  const auto* text =
      value == nullptr ? nullptr : std::get_if<std::string>(value);
  return text == nullptr ? "" : *text;
}

int Number(const Call& call, const char* key) {
  const auto* value = Find(call, key);
  if (value == nullptr) return 0;
  if (const auto* number = std::get_if<int32_t>(value)) return *number;
  if (const auto* number = std::get_if<int64_t>(value)) {
    return static_cast<int>(*number);
  }
  return 0;
}

struct Address {
  std::wstring scheme, host, path;
};

// Enough of a parser for http(s) addresses, without the port.
Address Parse(const std::wstring& uri) {
  Address address;
  const size_t colon = uri.find(L"://");
  if (colon == std::wstring::npos) return address;
  address.scheme = uri.substr(0, colon);
  const size_t from = colon + 3;
  const size_t end = uri.find_first_of(L"/?#", from);
  std::wstring host = uri.substr(from, end - from);
  const size_t port = host.find_last_of(L':');
  if (port != std::wstring::npos) host = host.substr(0, port);
  address.host = host;
  if (end != std::wstring::npos && uri[end] == L'/') {
    address.path = uri.substr(end, uri.find_first_of(L"?#", end) - end);
  }
  return address;
}

bool IsWeb(const Address& address) {
  return address.scheme == L"http" || address.scheme == L"https";
}

HWND CreateHost(HWND parent, DWORD style, DWORD extended, int x, int y,
                int width, int height) {
  static bool registered = false;
  if (!registered) {
    WNDCLASSW kind{};
    kind.lpfnWndProc = DefWindowProcW;
    kind.hInstance = GetModuleHandle(nullptr);
    kind.lpszClassName = kClass;
    RegisterClassW(&kind);
    registered = true;
  }
  return CreateWindowExW(extended, kClass, L"", style, x, y, width, height,
                         parent, nullptr, GetModuleHandle(nullptr), nullptr);
}

}  // namespace

struct ArdoiseWeb::Pages : std::enable_shared_from_this<ArdoiseWeb::Pages> {
  HWND window = nullptr, view = nullptr;
  std::unique_ptr<Channel> web_channel, backstage_channel;

  // One for both pages: they share the browser's processes.
  ComPtr<ICoreWebView2Environment> environment;
  bool is_creating = false;
  std::vector<std::function<void(HRESULT)>> waiting;

  // The board.
  HWND board_host = nullptr;
  ComPtr<ICoreWebView2Controller> board_controller;
  ComPtr<ICoreWebView2> board;
  std::wstring board_site;  // the only one that opens here

  // The rehearsals.
  HWND stage_host = nullptr;
  ComPtr<ICoreWebView2Controller> stage_controller;
  ComPtr<ICoreWebView2> stage;
  Result opening;  // answered once the page is there
  std::map<int, Result> calls;
  int last_call = 0;
  int stage_width = 1280, stage_height = 900;
  // A page that was closed while it was being made is not wanted any more.
  int stage_age = 0;

  // ------------------------------------------------------------ both pages

  void WithEnvironment(std::function<void(HRESULT)> then) {
    if (environment) return then(S_OK);
    waiting.push_back(std::move(then));
    if (is_creating) return;
    is_creating = true;

    PWSTR local = nullptr;
    SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr, &local);
    const std::wstring folder = Taken(local) + L"\\Ardoise\\web";
    auto options = Microsoft::WRL::Make<CoreWebView2EnvironmentOptions>();
    // The rehearsals are drawn even though nobody can see them, and the sound
    // of a lesson does not wait for a click.
    options->put_AdditionalBrowserArguments(
        L"--disable-features=CalculateNativeWinOcclusion "
        L"--disable-backgrounding-occluded-windows "
        L"--disable-renderer-backgrounding "
        L"--autoplay-policy=no-user-gesture-required");
    const std::weak_ptr<Pages> weak = weak_from_this();
    const HRESULT started = CreateCoreWebView2EnvironmentWithOptions(
        nullptr, folder.c_str(), options.Get(),
        Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
            [weak](HRESULT result, ICoreWebView2Environment* made) -> HRESULT {
              if (auto self = weak.lock()) {
                self->environment = made;
                self->EnvironmentReady(SUCCEEDED(result) && made ? S_OK
                                                                 : E_FAIL);
              }
              return S_OK;
            })
            .Get());
    // without WebView2 on this computer, the callback never comes
    if (FAILED(started)) EnvironmentReady(started);
  }

  void EnvironmentReady(HRESULT result) {
    is_creating = false;
    std::vector<std::function<void(HRESULT)>> now;
    now.swap(waiting);
    for (const auto& then : now) then(result);
  }

  static void Quiet(ICoreWebView2* page) {
    ComPtr<ICoreWebView2Settings> settings;
    if (FAILED(page->get_Settings(&settings))) return;
    settings->put_IsStatusBarEnabled(FALSE);
    settings->put_AreDefaultContextMenusEnabled(FALSE);
    settings->put_IsZoomControlEnabled(FALSE);
    ComPtr<ICoreWebView2Settings3> keys;
    if (SUCCEEDED(settings.As(&keys))) {
      keys->put_AreBrowserAcceleratorKeysEnabled(FALSE);
    }
    ComPtr<ICoreWebView2Settings5> pinch;
    if (SUCCEEDED(settings.As(&pinch))) pinch->put_IsPinchZoomEnabled(FALSE);
    ComPtr<ICoreWebView2Settings6> swipe;
    if (SUCCEEDED(settings.As(&swipe))) {
      swipe->put_IsSwipeNavigationEnabled(FALSE);
    }
  }

  // -------------------------------------------------------------- the board

  void OnBoardCall(const Call& call, Result result) {
    const std::string& method = call.method_name();
    if (method == "cookie") return Cookie(Wide(Text(call, "url")), result);
    if (method == "load") {
      const std::wstring url = Wide(Text(call, "url"));
      const std::string background = Text(call, "background");
      board_site = Parse(url).host;
      return WithBoard([this, url, background, result](HRESULT made) {
        if (FAILED(made)) {
          return result->Error("webview2", "WebView2 is not on this computer");
        }
        SetBackground(background);
        board->Navigate(url.c_str());
        result->Success();
      });
    }
    if (method == "show") {
      if (board) {
        const double scale = GetDpiForWindow(window) / 96.0;
        const auto place = [&call, scale](const char* key) {
          return static_cast<int>(Number(call, key) * scale + .5);
        };
        const int width = place("width"), height = place("height");
        const bool was_hidden = !IsWindowVisible(board_host);
        SetWindowPos(board_host, HWND_TOP, place("x"), place("y"), width,
                     height, SWP_SHOWWINDOW | SWP_NOACTIVATE);
        board_controller->put_Bounds({0, 0, width, height});
        board_controller->put_IsVisible(TRUE);
        if (was_hidden) {
          board_controller->MoveFocus(
              COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC);
        }
      }
    } else if (method == "hide") {
      // a page of the app is over the board, which stays as it is
      HideBoard();
    } else if (method == "close") {
      // so that the server no longer counts this screen
      if (board) board->Navigate(L"about:blank");
      HideBoard();
    } else {
      return result->NotImplemented();
    }
    result->Success();
  }

  void HideBoard() {
    if (!board) return;
    ShowWindow(board_host, SW_HIDE);
    SetFocus(view);
  }

  void WithBoard(std::function<void(HRESULT)> then) {
    if (board) return then(S_OK);
    const auto self = shared_from_this();
    WithEnvironment([self, then](HRESULT result) {
      if (FAILED(result)) return then(result);
      if (self->board_host == nullptr) {
        self->board_host =
            CreateHost(self->window, WS_CHILD | WS_CLIPSIBLINGS, 0, 0, 0, 0, 0);
      }
      const std::weak_ptr<Pages> weak = self;
      self->environment->CreateCoreWebView2Controller(
          self->board_host,
          Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
              [weak, then](HRESULT made,
                           ICoreWebView2Controller* controller) -> HRESULT {
                const auto self = weak.lock();
                if (!self) return S_OK;
                if (FAILED(made) || controller == nullptr) {
                  then(FAILED(made) ? made : E_FAIL);
                  return S_OK;
                }
                if (!self->board) {
                  self->board_controller = controller;
                  controller->get_CoreWebView2(&self->board);
                  self->SetUpBoard();
                }
                then(S_OK);
                return S_OK;
              })
              .Get());
    });
  }

  void SetBackground(const std::string& color) {
    ComPtr<ICoreWebView2Controller2> controller;
    if (color.size() != 7 || FAILED(board_controller.As(&controller))) return;
    const unsigned long rgb = strtoul(color.c_str() + 1, nullptr, 16);
    controller->put_DefaultBackgroundColor(
        {255, static_cast<BYTE>(rgb >> 16), static_cast<BYTE>(rgb >> 8),
         static_cast<BYTE>(rgb)});
  }

  // Tells Dart how the page went: an HTTP status, or 0 without a network.
  void Report(int status) {
    LPWSTR source = nullptr;
    board->get_Source(&source);
    web_channel->InvokeMethod(
        "loaded",
        std::make_unique<EncodableValue>(EncodableMap{
            {EncodableValue("status"), EncodableValue(status)},
            {EncodableValue("path"),
             EncodableValue(Utf8(Parse(Taken(source)).path))},
        }));
  }

  void SetUpBoard() {
    Quiet(board.Get());
    const std::weak_ptr<Pages> weak = weak_from_this();
    EventRegistrationToken token;
    // Other sites open in the browser. The folders and the teacher's sessions
    // are the app's.
    board->add_NavigationStarting(
        Callback<ICoreWebView2NavigationStartingEventHandler>(
            [weak](ICoreWebView2*,
                   ICoreWebView2NavigationStartingEventArgs* args) -> HRESULT {
              const auto self = weak.lock();
              if (!self) return S_OK;
              LPWSTR taken = nullptr;
              args->get_Uri(&taken);
              const std::wstring uri = Taken(taken);
              const Address address = Parse(uri);
              if (!IsWeb(address)) return S_OK;
              if (address.host == self->board_site) {
                if (address.path == L"/hall" || address.path == L"/claude") {
                  args->put_Cancel(TRUE);
                  self->web_channel->InvokeMethod(Utf8(address.path.substr(1)),
                                                  nullptr);
                }
                return S_OK;
              }
              args->put_Cancel(TRUE);
              BOOL by_user = FALSE;
              args->get_IsUserInitiated(&by_user);
              if (by_user) Browse(uri);
              return S_OK;
            })
            .Get(),
        &token);
    board->add_NewWindowRequested(
        Callback<ICoreWebView2NewWindowRequestedEventHandler>(
            [weak](ICoreWebView2* page,
                   ICoreWebView2NewWindowRequestedEventArgs* args) -> HRESULT {
              args->put_Handled(TRUE);
              const auto self = weak.lock();
              if (!self) return S_OK;
              LPWSTR taken = nullptr;
              args->get_Uri(&taken);
              const std::wstring uri = Taken(taken);
              const Address address = Parse(uri);
              BOOL by_user = FALSE;
              args->get_IsUserInitiated(&by_user);
              if (address.host == self->board_site) {
                page->Navigate(uri.c_str());
              } else if (by_user && IsWeb(address)) {
                Browse(uri);
              }
              return S_OK;
            })
            .Get(),
        &token);
    board->add_NavigationCompleted(
        Callback<ICoreWebView2NavigationCompletedEventHandler>(
            [weak](ICoreWebView2*,
                   ICoreWebView2NavigationCompletedEventArgs* args) -> HRESULT {
              const auto self = weak.lock();
              if (!self) return S_OK;
              COREWEBVIEW2_WEB_ERROR_STATUS error;
              args->get_WebErrorStatus(&error);
              // A page replaced by the next one is not a failure.
              if (error == COREWEBVIEW2_WEB_ERROR_STATUS_OPERATION_CANCELED) {
                return S_OK;
              }
              LPWSTR source = nullptr;
              self->board->get_Source(&source);
              if (Taken(source) == L"about:blank") return S_OK;
              int status = 0;
              ComPtr<ICoreWebView2NavigationCompletedEventArgs2> more;
              if (SUCCEEDED(args->QueryInterface(IID_PPV_ARGS(&more)))) {
                more->get_HttpStatusCode(&status);
              }
              self->Report(status);
              return S_OK;
            })
            .Get(),
        &token);
    board->add_ProcessFailed(
        Callback<ICoreWebView2ProcessFailedEventHandler>(
            [weak](ICoreWebView2* page,
                   ICoreWebView2ProcessFailedEventArgs* args) -> HRESULT {
              COREWEBVIEW2_PROCESS_FAILED_KIND kind;
              args->get_ProcessFailedKind(&kind);
              // what was written is in the journal: the page finds it again
              if (kind ==
                  COREWEBVIEW2_PROCESS_FAILED_KIND_RENDER_PROCESS_EXITED) {
                page->Reload();
              }
              return S_OK;
            })
            .Get(),
        &token);
  }

  static void Browse(const std::wstring& uri) {
    ShellExecuteW(nullptr, L"open", uri.c_str(), nullptr, nullptr,
                  SW_SHOWNORMAL);
  }

  // Answers with the header a request to that address would have.
  void Cookie(const std::wstring& url, Result result) {
    WithBoard([this, url, result](HRESULT made) {
      ComPtr<ICoreWebView2_2> page;
      ComPtr<ICoreWebView2CookieManager> manager;
      if (FAILED(made) || FAILED(board.As(&page)) ||
          FAILED(page->get_CookieManager(&manager))) {
        return result->Success(EncodableValue(""));
      }
      const HRESULT asked = manager->GetCookies(
          url.c_str(),
          Callback<ICoreWebView2GetCookiesCompletedHandler>(
              [result](HRESULT, ICoreWebView2CookieList* list) -> HRESULT {
                std::wstring header;
                UINT count = 0;
                if (list != nullptr) list->get_Count(&count);
                for (UINT i = 0; i < count; i++) {
                  ComPtr<ICoreWebView2Cookie> cookie;
                  if (FAILED(list->GetValueAtIndex(i, &cookie))) continue;
                  LPWSTR name = nullptr, value = nullptr;
                  cookie->get_Name(&name);
                  cookie->get_Value(&value);
                  if (!header.empty()) header += L"; ";
                  header += Taken(name) + L"=" + Taken(value);
                }
                result->Success(EncodableValue(Utf8(header)));
                return S_OK;
              })
              .Get());
      if (FAILED(asked)) result->Success(EncodableValue(""));
    });
  }

  // --------------------------------------------------------- the rehearsals

  void OnStageCall(const Call& call, Result result) {
    const std::string& method = call.method_name();
    if (method == "ouvrir") {
      Opened("replaced");
      opening = result;
      const std::wstring url = Wide(Text(call, "url"));
      return WithStage([this, url](HRESULT made) {
        if (FAILED(made)) return Opened("no WebView2");
        stage->Navigate(url.c_str());
      });
    }
    if (method == "taille") {
      stage_width = Number(call, "w");
      stage_height = Number(call, "h");
      SizeStage();
      return result->Success();
    }
    if (method == "fermer") {
      CloseStage();
      return result->Success();
    }
    if (method == "appel") {
      if (!stage) return result->Error("page", "closed");
      const int id = ++last_call;
      calls[id] = result;
      const std::string number = std::to_string(id);
      const std::string code =
          "(async () => { const say = text => "
          "window.chrome.webview.postMessage(text); try { const r = await (" +
          Text(call, "code") + "); say('" + number +
          " ok ' + JSON.stringify(r ?? null)); } catch (e) { say('" + number +
          " js ' + String(e?.message ?? e)); } })()";
      stage->ExecuteScript(Wide(code).c_str(), nullptr);
      return;
    }
    if (method == "photo") return Photograph(result);
    result->NotImplemented();
  }

  void Opened(const char* problem) {
    if (!opening) return;
    const Result result = opening;
    opening = nullptr;
    if (problem == nullptr) {
      result->Success();
    } else {
      result->Error("page", problem);
    }
  }

  void WithStage(std::function<void(HRESULT)> then) {
    if (stage) return then(S_OK);
    const auto self = shared_from_this();
    const int age = stage_age;
    WithEnvironment([self, then, age](HRESULT result) {
      if (FAILED(result)) return then(result);
      if (age != self->stage_age) return;
      if (self->stage_host == nullptr) {
        // far from every screen, and in no list of windows
        self->stage_host = CreateHost(
            nullptr, WS_POPUP, WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, -32000,
            -32000, self->stage_width, self->stage_height);
        ShowWindow(self->stage_host, SW_SHOWNOACTIVATE);
      }
      const std::weak_ptr<Pages> weak = self;
      self->environment->CreateCoreWebView2Controller(
          self->stage_host,
          Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
              [weak, then, age](HRESULT made,
                                ICoreWebView2Controller* controller) -> HRESULT {
                const auto self = weak.lock();
                if (!self) return S_OK;
                if (age != self->stage_age) {
                  if (controller != nullptr) controller->Close();
                  return S_OK;
                }
                if (FAILED(made) || controller == nullptr) {
                  then(FAILED(made) ? made : E_FAIL);
                  return S_OK;
                }
                if (!self->stage) {
                  self->stage_controller = controller;
                  controller->get_CoreWebView2(&self->stage);
                  self->SetUpStage();
                }
                then(S_OK);
                return S_OK;
              })
              .Get());
    });
  }

  void SetUpStage() {
    Quiet(stage.Get());
    SizeStage();
    const std::weak_ptr<Pages> weak = weak_from_this();
    EventRegistrationToken token;
    stage->add_NavigationCompleted(
        Callback<ICoreWebView2NavigationCompletedEventHandler>(
            [weak](ICoreWebView2*,
                   ICoreWebView2NavigationCompletedEventArgs* args) -> HRESULT {
              const auto self = weak.lock();
              if (!self) return S_OK;
              COREWEBVIEW2_WEB_ERROR_STATUS error;
              args->get_WebErrorStatus(&error);
              if (error == COREWEBVIEW2_WEB_ERROR_STATUS_OPERATION_CANCELED) {
                return S_OK;
              }
              BOOL is_there = FALSE;
              args->get_IsSuccess(&is_there);
              self->Opened(is_there ? nullptr : "not loaded");
              return S_OK;
            })
            .Get(),
        &token);
    // What a script promised: « <its number> <ok|js> <what it says> ».
    stage->add_WebMessageReceived(
        Callback<ICoreWebView2WebMessageReceivedEventHandler>(
            [weak](ICoreWebView2*,
                   ICoreWebView2WebMessageReceivedEventArgs* args) -> HRESULT {
              const auto self = weak.lock();
              LPWSTR taken = nullptr;
              if (!self || FAILED(args->TryGetWebMessageAsString(&taken))) {
                return S_OK;
              }
              const std::string message = Utf8(Taken(taken));
              const size_t space = message.find(' ');
              if (space == std::string::npos || message.size() < space + 4) {
                return S_OK;
              }
              const auto call =
                  self->calls.find(atoi(message.substr(0, space).c_str()));
              if (call == self->calls.end()) return S_OK;
              const Result result = call->second;
              self->calls.erase(call);
              const std::string said = message.substr(space + 4);
              if (message.compare(space + 1, 2, "ok") == 0) {
                result->Success(EncodableValue(said));
              } else {
                result->Error("js", said);
              }
              return S_OK;
            })
            .Get(),
        &token);
    stage->add_ProcessFailed(
        Callback<ICoreWebView2ProcessFailedEventHandler>(
            [weak](ICoreWebView2*,
                   ICoreWebView2ProcessFailedEventArgs*) -> HRESULT {
              if (const auto self = weak.lock()) self->CloseStage();
              return S_OK;
            })
            .Get(),
        &token);
  }

  // A pixel of the page is one of the picture, whatever the screen.
  void SizeStage() {
    if (!stage) return;
    SetWindowPos(stage_host, nullptr, 0, 0, stage_width, stage_height,
                 SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
    stage_controller->put_Bounds({0, 0, stage_width, stage_height});
    const std::wstring size =
        L"{\"width\":" + std::to_wstring(stage_width) + L",\"height\":" +
        std::to_wstring(stage_height) +
        L",\"deviceScaleFactor\":1,\"mobile\":false}";
    stage->CallDevToolsProtocolMethod(L"Emulation.setDeviceMetricsOverride",
                                      size.c_str(), nullptr);
  }

  void Photograph(Result result) {
    if (!stage) return result->Error("page", "closed");
    const HRESULT asked = stage->CallDevToolsProtocolMethod(
        L"Page.captureScreenshot", L"{\"format\":\"png\"}",
        Callback<ICoreWebView2CallDevToolsProtocolMethodCompletedHandler>(
            [result](HRESULT error, LPCWSTR json) -> HRESULT {
              // {"data":"<base64>"}
              const std::string answer = json == nullptr ? "" : Utf8(json);
              const std::string key = "\"data\":\"";
              const size_t from = answer.find(key);
              const size_t to = from == std::string::npos
                                    ? from
                                    : answer.find('"', from + key.size());
              if (FAILED(error) || to == std::string::npos) {
                result->Error("photo", "no picture");
                return S_OK;
              }
              const char* data = answer.data() + from + key.size();
              const DWORD length = static_cast<DWORD>(to - from - key.size());
              DWORD size = 0;
              CryptStringToBinaryA(data, length, CRYPT_STRING_BASE64, nullptr,
                                   &size, nullptr, nullptr);
              std::vector<uint8_t> png(size);
              CryptStringToBinaryA(data, length, CRYPT_STRING_BASE64,
                                   png.data(), &size, nullptr, nullptr);
              result->Success(EncodableValue(std::move(png)));
              return S_OK;
            })
            .Get());
    if (FAILED(asked)) result->Error("photo", "refused");
  }

  void CloseStage() {
    stage_age++;
    Opened("closed");
    std::map<int, Result> left;
    left.swap(calls);
    for (const auto& [id, result] : left) result->Error("page", "closed");
    if (stage_controller) stage_controller->Close();
    stage = nullptr;
    stage_controller = nullptr;
    if (stage_host != nullptr) DestroyWindow(stage_host);
    stage_host = nullptr;
  }
};

ArdoiseWeb::ArdoiseWeb(flutter::BinaryMessenger* messenger, HWND window,
                       HWND view)
    : pages_(std::make_shared<Pages>()) {
  pages_->window = window;
  pages_->view = view;
  const auto* codec = &flutter::StandardMethodCodec::GetInstance();
  Pages* pages = pages_.get();
  pages->web_channel =
      std::make_unique<Channel>(messenger, "ardoise/web", codec);
  pages->web_channel->SetMethodCallHandler(
      [pages](const Call& call, auto result) {
        pages->OnBoardCall(call, Result(std::move(result)));
      });
  pages->backstage_channel =
      std::make_unique<Channel>(messenger, "ardoise/coulisse", codec);
  pages->backstage_channel->SetMethodCallHandler(
      [pages](const Call& call, auto result) {
        pages->OnStageCall(call, Result(std::move(result)));
      });
}

ArdoiseWeb::~ArdoiseWeb() {
  pages_->web_channel->SetMethodCallHandler(nullptr);
  pages_->backstage_channel->SetMethodCallHandler(nullptr);
  pages_->CloseStage();
  if (pages_->board_controller) pages_->board_controller->Close();
}

void ArdoiseWeb::Moved() {
  if (pages_->board_controller) {
    pages_->board_controller->NotifyParentWindowPositionChanged();
  }
}
