#include "ardoise_view.h"

#include <webkit2/webkit2.h>

#include <cstring>

namespace {

struct Ardoise {
  bool eraser = false;
  GtkOverlay* overlay;
  FlView* view;
  FlMethodChannel* channel;
  WebKitWebContext* context;  // created the first time it's needed
  WebKitWebView* web;
  GdkRectangle place;
  gchar* host;  // the only site that opens here
  GString* points = g_string_new(nullptr);  // of the pen, not sent yet
  bool pen_down = false;
  bool pen_landed = false;
  bool ticking = false;
  guint32 pen_since = 0;
  int pen_contact = -1;  // how long it touched, once it's lifted
};

double get_number(FlValue* args, const char* key) {
  FlValue* value = fl_value_lookup_string(args, key);
  if (value == nullptr) return 0;
  return fl_value_get_type(value) == FL_VALUE_TYPE_INT
             ? static_cast<double>(fl_value_get_int(value))
             : fl_value_get_float(value);
}

gboolean place_cb(GtkOverlay*, GtkWidget*, GdkRectangle* allocation,
                  gpointer data) {
  *allocation = static_cast<Ardoise*>(data)->place;
  return TRUE;
}

// Tells Dart how the page went: an HTTP status, or 0 without a network.
void report(Ardoise* self, int status) {
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(args, "status", fl_value_new_int(status));
  const gchar* uri = webkit_web_view_get_uri(self->web);
  g_autoptr(GUri) parsed =
      uri ? g_uri_parse(uri, G_URI_FLAGS_NONE, nullptr) : nullptr;
  fl_value_set_string_take(
      args, "path",
      fl_value_new_string(parsed ? g_uri_get_path(parsed) : ""));
  fl_method_channel_invoke_method(self->channel, "loaded", args, nullptr,
                                  nullptr, nullptr);
}

void load_changed_cb(WebKitWebView* web, WebKitLoadEvent event, gpointer data) {
  if (event != WEBKIT_LOAD_COMMITTED) return;
  WebKitWebResource* page = webkit_web_view_get_main_resource(web);
  WebKitURIResponse* response =
      page ? webkit_web_resource_get_response(page) : nullptr;
  if (response != nullptr) {
    report(static_cast<Ardoise*>(data),
           webkit_uri_response_get_status_code(response));
  }
}

gboolean load_failed_cb(WebKitWebView*, WebKitLoadEvent, gchar*, GError* error,
                        gpointer data) {
  // A page replaced by the next one is not a failure.
  if (g_error_matches(error, WEBKIT_NETWORK_ERROR,
                      WEBKIT_NETWORK_ERROR_CANCELLED) ||
      g_error_matches(error, WEBKIT_POLICY_ERROR,
                      WEBKIT_POLICY_ERROR_FRAME_LOAD_INTERRUPTED_BY_POLICY_CHANGE)) {
    return FALSE;
  }
  report(static_cast<Ardoise*>(data), 0);
  return TRUE;
}

// Other sites open in the browser.
gboolean decide_policy_cb(WebKitWebView*, WebKitPolicyDecision* decision,
                          WebKitPolicyDecisionType type, gpointer data) {
  auto* self = static_cast<Ardoise*>(data);
  if (type == WEBKIT_POLICY_DECISION_TYPE_RESPONSE) return FALSE;
  WebKitNavigationAction* action =
      webkit_navigation_policy_decision_get_navigation_action(
          WEBKIT_NAVIGATION_POLICY_DECISION(decision));
  const gchar* uri = webkit_uri_request_get_uri(
      webkit_navigation_action_get_request(action));
  g_autoptr(GUri) parsed = g_uri_parse(uri, G_URI_FLAGS_NONE, nullptr);
  if (parsed == nullptr) return FALSE;
  const gchar* scheme = g_uri_get_scheme(parsed);
  if (strcmp(scheme, "http") != 0 && strcmp(scheme, "https") != 0) return FALSE;

  const bool own = g_strcmp0(g_uri_get_host(parsed), self->host) == 0;
  const gchar* path = g_uri_get_path(parsed);
  if (own && (strcmp(path, "/hall") == 0 || strcmp(path, "/claude") == 0)) {
    // The folders and the teacher's sessions are the app's.
    webkit_policy_decision_ignore(decision);
    fl_method_channel_invoke_method(self->channel, path + 1, nullptr, nullptr,
                                    nullptr, nullptr);
    return TRUE;
  }
  if (own && type == WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION) {
    return FALSE;
  }
  webkit_policy_decision_ignore(decision);
  if (own) {
    webkit_web_view_load_uri(self->web, uri);
  } else if (webkit_navigation_action_is_user_gesture(action)) {
    GtkWidget* top = gtk_widget_get_toplevel(GTK_WIDGET(self->overlay));
    gtk_show_uri_on_window(GTK_WINDOW(top), uri, GDK_CURRENT_TIME, nullptr);
  }
  return TRUE;
}

// WebKit gives the pages every pen as a mouse, so the board is told when the
// eraser side of the pen (or the button that stands for it) comes near.
void send_points(Ardoise* self) {
  if (self->points->len == 0 && self->pen_contact < 0) return;
  g_autofree gchar* script =
      g_strdup_printf("window.ardoisePoints?.(%s, [%s], %d)",
                      self->pen_landed ? "true" : "false", self->points->str,
                      self->pen_contact);
  self->pen_contact = -1;
  self->pen_landed = false;
  g_string_truncate(self->points, 0);
  webkit_web_view_evaluate_javascript(self->web, script, -1, nullptr, nullptr,
                                      nullptr, nullptr, nullptr);
}

gboolean send_points_cb(GtkWidget*, GdkFrameClock*, gpointer data) {
  auto* self = static_cast<Ardoise*>(data);
  send_points(self);
  if (self->pen_down) return G_SOURCE_CONTINUE;
  self->ticking = false;
  return G_SOURCE_REMOVE;
}

// The pressure, and every point of the pen: WebKit keeps one point per frame.
void follow_pen(Ardoise* self, GdkEvent* event) {
  const bool press =
      event->type == GDK_BUTTON_PRESS && event->button.button == 1;
  const bool release =
      event->type == GDK_BUTTON_RELEASE && event->button.button == 1;
  // The button was let go without a word: what follows is not drawn.
  GdkModifierType held;
  if (event->type == GDK_MOTION_NOTIFY && self->pen_down &&
      gdk_event_get_state(event, &held) && !(held & GDK_BUTTON1_MASK)) {
    send_points(self);
    self->pen_down = false;
    return;
  }
  if (!press && !(self->pen_down &&
                  (release || event->type == GDK_MOTION_NOTIFY))) {
    return;
  }
  gdouble x, y, pressure;
  GdkDevice* device = gdk_event_get_source_device(event);
  const bool pen =
      device != nullptr && gdk_device_get_source(device) == GDK_SOURCE_PEN &&
      gdk_event_get_axis(event, GDK_AXIS_PRESSURE, &pressure) &&
      gdk_event_get_coords(event, &x, &y);
  if (press) {
    if (!pen) return;
    self->pen_down = self->pen_landed = true;
    self->pen_since = gdk_event_get_time(event);
    self->pen_contact = -1;
    g_string_truncate(self->points, 0);
  }
  if (pen && !release) {
    // never with the comma of the user's language
    gchar number[3][G_ASCII_DTOSTR_BUF_SIZE];
    g_ascii_formatd(number[0], G_ASCII_DTOSTR_BUF_SIZE, "%.2f", x);
    g_ascii_formatd(number[1], G_ASCII_DTOSTR_BUF_SIZE, "%.2f", y);
    g_ascii_formatd(number[2], G_ASCII_DTOSTR_BUF_SIZE, "%.5f", pressure);
    g_string_append_printf(self->points, "%s%s,%s,%s",
                           self->points->len > 0 ? "," : "", number[0],
                           number[1], number[2]);
  }
  if (release) {
    self->pen_down = false;
    self->pen_contact =
        static_cast<int>(gdk_event_get_time(event) - self->pen_since);
  }
  // The page must know them before it hears of the button.
  if (press || release) send_points(self);
  if (press && !self->ticking) {
    self->ticking = true;
    gtk_widget_add_tick_callback(GTK_WIDGET(self->web), send_points_cb, self,
                                 nullptr);
  }
}

gboolean event_cb(GtkWidget* widget, GdkEvent* event, gpointer data) {
  auto* self = static_cast<Ardoise*>(data);
  follow_pen(self, event);
  if (event->type != GDK_MOTION_NOTIFY && event->type != GDK_BUTTON_PRESS) {
    return FALSE;
  }
  GdkDevice* device = gdk_event_get_source_device(event);
  const bool eraser =
      device != nullptr && gdk_device_get_source(device) == GDK_SOURCE_ERASER;
  if (eraser == self->eraser) return FALSE;
  self->eraser = eraser;
  webkit_web_view_evaluate_javascript(
      WEBKIT_WEB_VIEW(widget),
      eraser ? "window.ardoiseGomme = true" : "window.ardoiseGomme = false", -1,
      nullptr, nullptr, nullptr, nullptr, nullptr);
  return FALSE;
}

// GTK paints what is under the board again for each of its frames: all of
// Flutter's window, copied back from the graphics card. Nobody sees it.
gboolean covered_cb(GtkWidget* view, cairo_t*, gpointer data) {
  auto* self = static_cast<Ardoise*>(data);
  if (self->web == nullptr || !gtk_widget_get_visible(GTK_WIDGET(self->web))) {
    return FALSE;
  }
  const GdkRectangle& place = self->place;
  return place.x <= 0 && place.y <= 0 &&
         place.x + place.width >= gtk_widget_get_allocated_width(view) &&
         place.y + place.height >= gtk_widget_get_allocated_height(view);
}

WebKitWebContext* get_context(Ardoise* self) {
  if (self->context != nullptr) return self->context;
  // On disk, so that this device stays authorised.
  g_autofree gchar* data_dir = g_build_filename(
      g_get_user_data_dir(), APPLICATION_ID, "ardoise-web", nullptr);
  g_autofree gchar* cache_dir = g_build_filename(
      g_get_user_cache_dir(), APPLICATION_ID, "ardoise-web", nullptr);
  g_autofree gchar* cookies =
      g_build_filename(data_dir, "cookies.sqlite", nullptr);
  g_mkdir_with_parents(data_dir, 0700);

  g_autoptr(WebKitWebsiteDataManager) manager = webkit_website_data_manager_new(
      "base-data-directory", data_dir, "base-cache-directory", cache_dir,
      nullptr);
  self->context = webkit_web_context_new_with_website_data_manager(manager);
  webkit_cookie_manager_set_persistent_storage(
      webkit_web_context_get_cookie_manager(self->context), cookies,
      WEBKIT_COOKIE_PERSISTENT_STORAGE_SQLITE);

  return self->context;
}

// Answers with the header a request to that address would have.
void cookies_cb(GObject* manager, GAsyncResult* result, gpointer data) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(data);
  GList* cookies = webkit_cookie_manager_get_cookies_finish(
      WEBKIT_COOKIE_MANAGER(manager), result, nullptr);
  g_autoptr(GString) header = g_string_new(nullptr);
  for (GList* item = cookies; item != nullptr; item = item->next) {
    auto* cookie = static_cast<SoupCookie*>(item->data);
    if (header->len > 0) g_string_append(header, "; ");
    g_string_append_printf(header, "%s=%s", soup_cookie_get_name(cookie),
                           soup_cookie_get_value(cookie));
  }
  g_list_free_full(cookies, reinterpret_cast<GDestroyNotify>(soup_cookie_free));
  g_autoptr(FlValue) value = fl_value_new_string(header->str);
  fl_method_call_respond_success(call, value, nullptr);
}

// Flutter draws with OpenGL, and from then on GTK sends each frame of the whole
// window through the graphics card, by way of the main memory. With a window of
// its own, the board goes straight to the screen (X11 only, no effect elsewhere).
void realize_cb(GtkWidget* web, gpointer) {
  GdkWindow* window = gtk_widget_get_window(web);
  if (window == nullptr) return;
  gdk_window_ensure_native(window);
  gdk_window_set_event_compression(window, FALSE);  // for the pen
}

void create_web(Ardoise* self) {
  self->web =
      WEBKIT_WEB_VIEW(webkit_web_view_new_with_context(get_context(self)));
  webkit_settings_set_media_playback_requires_user_gesture(
      webkit_web_view_get_settings(self->web), FALSE);
  webkit_settings_set_hardware_acceleration_policy(
      webkit_web_view_get_settings(self->web),
      WEBKIT_HARDWARE_ACCELERATION_POLICY_ALWAYS);
  g_signal_connect(self->web, "event", G_CALLBACK(event_cb), self);
  g_signal_connect_after(self->web, "realize", G_CALLBACK(realize_cb), nullptr);
  g_signal_connect(self->web, "load-changed", G_CALLBACK(load_changed_cb),
                   self);
  g_signal_connect(self->web, "load-failed", G_CALLBACK(load_failed_cb), self);
  g_signal_connect(self->web, "decide-policy", G_CALLBACK(decide_policy_cb),
                   self);
  gtk_overlay_add_overlay(self->overlay, GTK_WIDGET(self->web));
}

void method_cb(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  auto* self = static_cast<Ardoise*>(data);
  const gchar* method = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);

  if (strcmp(method, "cookie") == 0) {
    webkit_cookie_manager_get_cookies(
        webkit_web_context_get_cookie_manager(get_context(self)),
        fl_value_get_string(fl_value_lookup_string(args, "url")), nullptr,
        cookies_cb, g_object_ref(call));
    return;
  }
  if (strcmp(method, "load") == 0) {
    if (self->web == nullptr) create_web(self);
    const gchar* uri = fl_value_get_string(fl_value_lookup_string(args, "url"));
    g_autoptr(GUri) parsed = g_uri_parse(uri, G_URI_FLAGS_NONE, nullptr);
    g_free(self->host);
    self->host = parsed ? g_strdup(g_uri_get_host(parsed)) : nullptr;
    GdkRGBA background;
    if (gdk_rgba_parse(&background, fl_value_get_string(fl_value_lookup_string(
                                        args, "background")))) {
      webkit_web_view_set_background_color(self->web, &background);
    }
    webkit_web_view_load_uri(self->web, uri);
  } else if (strcmp(method, "show") == 0 && self->web != nullptr) {
    self->place = {static_cast<int>(get_number(args, "x")),
                   static_cast<int>(get_number(args, "y")),
                   static_cast<int>(get_number(args, "width")),
                   static_cast<int>(get_number(args, "height"))};
    if (!gtk_widget_get_visible(GTK_WIDGET(self->web))) {
      gtk_widget_show(GTK_WIDGET(self->web));
      gtk_widget_grab_focus(GTK_WIDGET(self->web));
    }
    gtk_widget_queue_resize(GTK_WIDGET(self->overlay));
  } else if (strcmp(method, "hide") == 0 && self->web != nullptr) {
    // a page of the app is over the board, which stays as it is
    gtk_widget_hide(GTK_WIDGET(self->web));
    gtk_widget_grab_focus(GTK_WIDGET(self->view));
  } else if (strcmp(method, "close") == 0 && self->web != nullptr) {
    // so that the server no longer counts this screen
    webkit_web_view_load_uri(self->web, "about:blank");
    gtk_widget_hide(GTK_WIDGET(self->web));
    gtk_widget_grab_focus(GTK_WIDGET(self->view));
  }
  fl_method_call_respond_success(call, nullptr, nullptr);
}

}  // namespace

void ardoise_view_setup(GtkWindow* window, FlView* view) {
  // Lives as long as the app.
  auto* self = new Ardoise();
  self->view = view;
  self->overlay = GTK_OVERLAY(gtk_overlay_new());
  gtk_container_add(GTK_CONTAINER(self->overlay), GTK_WIDGET(view));
  gtk_widget_show(GTK_WIDGET(self->overlay));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(self->overlay));
  g_signal_connect(self->overlay, "get-child-position", G_CALLBACK(place_cb),
                   self);
  g_signal_connect(view, "draw", G_CALLBACK(covered_cb), self);

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)), "ardoise/web",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, method_cb, self,
                                            nullptr);
}
