#include "ardoise_backstage.h"

#include <webkit2/webkit2.h>

#include <cstring>

namespace {

struct Backstage {
  FlMethodChannel* channel;
  WebKitWebContext* context;  // its own, so that nothing is kept on the disk
  GtkWidget* window;
  WebKitWebView* web;
  FlMethodCall* opening;  // answered once the page is there
  int width = 1280;
  int height = 900;
};

void fail(FlMethodCall* call, const char* code, const char* message) {
  fl_method_call_respond_error(call, code, message, nullptr, nullptr);
}

void opened(Backstage* self, const char* problem) {
  if (self->opening == nullptr) return;
  g_autoptr(FlMethodCall) call = self->opening;
  self->opening = nullptr;
  if (problem != nullptr) {
    fail(call, "page", problem);
  } else {
    fl_method_call_respond_success(call, nullptr, nullptr);
  }
}

void load_changed_cb(WebKitWebView*, WebKitLoadEvent event, gpointer data) {
  if (event == WEBKIT_LOAD_FINISHED) {
    opened(static_cast<Backstage*>(data), nullptr);
  }
}

gboolean load_failed_cb(WebKitWebView*, WebKitLoadEvent, gchar*, GError* error,
                        gpointer data) {
  opened(static_cast<Backstage*>(data), error->message);
  return TRUE;
}

void close_page(Backstage* self) {
  opened(self, "closed");
  if (self->web == nullptr) return;
  g_signal_handlers_disconnect_by_data(self->web, self);
  // a script that never ends would go on otherwise
  webkit_web_view_terminate_web_process(self->web);
  gtk_widget_destroy(self->window);
  self->window = nullptr;
  self->web = nullptr;
}

void ended_cb(WebKitWebView*, WebKitWebProcessTerminationReason,
              gpointer data) {
  auto* self = static_cast<Backstage*>(data);
  opened(self, "ended");
}

void resize(Backstage* self) {
  if (self->web == nullptr) return;
  gtk_widget_set_size_request(GTK_WIDGET(self->web), self->width,
                              self->height);
  gtk_window_resize(GTK_WINDOW(self->window), self->width, self->height);
}

void create_page(Backstage* self) {
  if (self->web != nullptr) return;
  if (self->context == nullptr) {
    self->context = webkit_web_context_new_ephemeral();
  }
  self->web = WEBKIT_WEB_VIEW(webkit_web_view_new_with_context(self->context));
  // pictures are read back from memory: the graphics card only gets in the way
  webkit_settings_set_hardware_acceleration_policy(
      webkit_web_view_get_settings(self->web),
      WEBKIT_HARDWARE_ACCELERATION_POLICY_NEVER);
  g_signal_connect(self->web, "load-changed", G_CALLBACK(load_changed_cb),
                   self);
  g_signal_connect(self->web, "load-failed", G_CALLBACK(load_failed_cb), self);
  g_signal_connect(self->web, "web-process-terminated", G_CALLBACK(ended_cb),
                   self);
  self->window = gtk_offscreen_window_new();
  gtk_container_add(GTK_CONTAINER(self->window), GTK_WIDGET(self->web));
  resize(self);
  gtk_widget_show_all(self->window);
}

void called_cb(GObject* web, GAsyncResult* result, gpointer data) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(data);
  g_autoptr(GError) error = nullptr;
  g_autoptr(JSCValue) value =
      webkit_web_view_call_async_javascript_function_finish(
          WEBKIT_WEB_VIEW(web), result, &error);
  if (value == nullptr) {
    fail(call, "js", error != nullptr ? error->message : "?");
    return;
  }
  g_autofree gchar* text = jsc_value_to_string(value);
  g_autoptr(FlValue) answer = fl_value_new_string(text);
  fl_method_call_respond_success(call, answer, nullptr);
}

cairo_status_t write_png(void* closure, const unsigned char* data,
                         unsigned int length) {
  g_byte_array_append(static_cast<GByteArray*>(closure), data, length);
  return CAIRO_STATUS_SUCCESS;
}

void shot_cb(GObject* web, GAsyncResult* result, gpointer data) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(data);
  g_autoptr(GError) error = nullptr;
  cairo_surface_t* surface = webkit_web_view_get_snapshot_finish(
      WEBKIT_WEB_VIEW(web), result, &error);
  if (surface == nullptr) {
    fail(call, "photo", error != nullptr ? error->message : "?");
    return;
  }
  g_autoptr(GByteArray) png = g_byte_array_new();
  cairo_surface_write_to_png_stream(surface, write_png, png);
  cairo_surface_destroy(surface);
  g_autoptr(FlValue) answer = fl_value_new_uint8_list(png->data, png->len);
  fl_method_call_respond_success(call, answer, nullptr);
}

const gchar* text_of(FlValue* args, const char* key) {
  return fl_value_get_string(fl_value_lookup_string(args, key));
}

void method_cb(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  auto* self = static_cast<Backstage*>(data);
  const gchar* method = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);

  if (strcmp(method, "ouvrir") == 0) {
    opened(self, "replaced");
    create_page(self);
    self->opening = FL_METHOD_CALL(g_object_ref(call));
    webkit_web_view_load_uri(self->web, text_of(args, "url"));
    return;
  }
  if (strcmp(method, "taille") == 0) {
    self->width = fl_value_get_int(fl_value_lookup_string(args, "w"));
    self->height = fl_value_get_int(fl_value_lookup_string(args, "h"));
    resize(self);
  } else if (strcmp(method, "fermer") == 0) {
    close_page(self);
  } else if (self->web == nullptr) {
    fail(call, "page", "closed");
    return;
  } else if (strcmp(method, "appel") == 0) {
    g_autofree gchar* body = g_strdup_printf(
        "return JSON.stringify((await (%s)) ?? null)", text_of(args, "code"));
    webkit_web_view_call_async_javascript_function(
        self->web, body, -1, nullptr, nullptr, nullptr, nullptr, called_cb,
        g_object_ref(call));
    return;
  } else if (strcmp(method, "photo") == 0) {
    webkit_web_view_get_snapshot(self->web, WEBKIT_SNAPSHOT_REGION_VISIBLE,
                                 WEBKIT_SNAPSHOT_OPTIONS_NONE, nullptr,
                                 shot_cb, g_object_ref(call));
    return;
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  fl_method_call_respond_success(call, nullptr, nullptr);
}

}  // namespace

void ardoise_backstage_setup(FlView* view) {
  // Lives as long as the app.
  auto* self = new Backstage();
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "ardoise/coulisse", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, method_cb, self,
                                            nullptr);
}
