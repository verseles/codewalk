#include "incoming_files.h"

#include <gtk/gtk.h>

namespace {

// Where a drag keeps the number Dart knows its drop by.
const char kDropId[] = "incoming-files-drop";

// Owned by the view, whose end frees it in incoming_files_free, the one place
// that lets go of what it holds. A drop holds nothing here: Dart reads the
// user's own files by their paths.
struct IncomingFiles {
  GtkWidget* view;
  FlMethodChannel* channel;
  // Dart's last word on whether a drop here would go in.
  gboolean accepted;
  // The drag over the view, and the time of its last move.
  GdkDragContext* over;
  guint time;
  // Tells Dart, a turn later, that the files left; 0 while there is none.
  guint leaving;
  gint last_drop;
};

void tell(IncomingFiles* self, const gchar* method, FlValue* arguments) {
  fl_method_channel_invoke_method(self->channel, method, arguments, nullptr,
                                  nullptr, nullptr);
}

FlValue* position(gint x, gint y) {
  FlValue* value = fl_value_new_map();
  fl_value_set_string_take(value, "x", fl_value_new_float(x));
  fl_value_set_string_take(value, "y", fl_value_new_float(y));
  return value;
}

// The local files |data| names, as Dart reads them. Nothing is fetched: a
// remote address is refused. The one reader of a selection's files.
FlValue* read_files(GtkSelectionData* data) {
  FlValue* value = fl_value_new_map();
  g_autoptr(FlValue) files = fl_value_new_list();
  g_autoptr(FlValue) refused = fl_value_new_list();
  // Also asks the FileTransfer portal, for an app in a sandbox.
  g_auto(GStrv) uris = gtk_selection_data_get_uris(data);
  if (uris == nullptr || uris[0] == nullptr) {
    fl_value_append_take(
        refused, fl_value_new_string(gtk_selection_data_get_length(data) < 0
                                         ? "unreadable"
                                         : "notAFile"));
  }
  for (gchar** uri = uris; uri != nullptr && *uri != nullptr; uri++) {
    g_autofree gchar* host = nullptr;
    g_autofree gchar* path = g_filename_from_uri(*uri, &host, nullptr);
    if (path == nullptr ||
        (host != nullptr && *host != '\0' &&
         g_ascii_strcasecmp(host, "localhost") != 0 &&
         g_ascii_strcasecmp(host, g_get_host_name()) != 0)) {
      fl_value_append_take(refused, fl_value_new_string("notAFile"));
      continue;
    }
    // Dart's strings hold no other bytes.
    if (!g_utf8_validate(path, -1, nullptr)) {
      fl_value_append_take(refused, fl_value_new_string("unreadable"));
      continue;
    }
    g_autoptr(FlValue) file = fl_value_new_map();
    fl_value_set_string_take(file, "path", fl_value_new_string(path));
    fl_value_append(files, file);
  }
  fl_value_set_string(value, "files", files);
  fl_value_set_string(value, "refused", refused);
  return value;
}

void answer(IncomingFiles* self) {
  if (self->over != nullptr) {
    gdk_drag_status(self->over,
                    self->accepted ? GDK_ACTION_COPY
                                   : static_cast<GdkDragAction>(0),
                    self->time);
  }
}

gboolean left_cb(gpointer user_data) {
  IncomingFiles* self = static_cast<IncomingFiles*>(user_data);
  self->leaving = 0;
  tell(self, "left", nullptr);
  return G_SOURCE_REMOVE;
}

void stay(IncomingFiles* self) {
  if (self->leaving != 0) {
    g_source_remove(self->leaving);
    self->leaving = 0;
  }
}

gboolean motion_cb(GtkWidget* widget, GdkDragContext* context, gint x, gint y,
                   guint time, gpointer user_data) {
  IncomingFiles* self = static_cast<IncomingFiles*>(user_data);
  if (gtk_drag_dest_find_target(widget, context, nullptr) == GDK_NONE) {
    return FALSE;
  }
  stay(self);
  g_set_object(&self->over, context);
  self->time = time;
  g_autoptr(FlValue) at = position(x, y);
  tell(self, "over", at);
  // What Dart answers this move with follows, if it changes anything.
  answer(self);
  return TRUE;
}

// GTK says that the files left just before it says that they were dropped, so
// Dart hears of it only if no drop follows.
void leave_cb(GtkWidget* widget, GdkDragContext* context, guint time,
              gpointer user_data) {
  IncomingFiles* self = static_cast<IncomingFiles*>(user_data);
  g_clear_object(&self->over);
  if (self->leaving == 0) self->leaving = g_idle_add(left_cb, self);
}

gboolean drop_cb(GtkWidget* widget, GdkDragContext* context, gint x, gint y,
                 guint time, gpointer user_data) {
  IncomingFiles* self = static_cast<IncomingFiles*>(user_data);
  GdkAtom target = gtk_drag_dest_find_target(widget, context, nullptr);
  if (!self->accepted || target == GDK_NONE) return FALSE;
  stay(self);
  const gint id = ++self->last_drop;
  g_object_set_data(G_OBJECT(context), kDropId, GINT_TO_POINTER(id));
  g_autoptr(FlValue) at = position(x, y);
  fl_value_set_string_take(at, "id", fl_value_new_int(id));
  tell(self, "dropped", at);
  gtk_drag_get_data(widget, context, target, time);
  return TRUE;
}

void received_cb(GtkWidget* widget, GdkDragContext* context, gint x, gint y,
                 GtkSelectionData* data, guint info, guint time,
                 gpointer user_data) {
  IncomingFiles* self = static_cast<IncomingFiles*>(user_data);
  g_autoptr(FlValue) files = read_files(data);
  const gint id =
      GPOINTER_TO_INT(g_object_get_data(G_OBJECT(context), kDropId));
  fl_value_set_string_take(files, "id", fl_value_new_int(id));
  tell(self, "files", files);
  gtk_drag_finish(context, TRUE, FALSE, time);
}

void call_cb(FlMethodChannel* channel, FlMethodCall* call, gpointer user_data) {
  IncomingFiles* self = static_cast<IncomingFiles*>(user_data);
  const gchar* method = fl_method_call_get_name(call);
  if (g_strcmp0(method, "accept") == 0) {
    FlValue* accepted = fl_method_call_get_args(call);
    self->accepted = fl_value_get_type(accepted) == FL_VALUE_TYPE_BOOL &&
                     fl_value_get_bool(accepted);
    answer(self);
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (g_strcmp0(method, "release") == 0) {
    // Dart reads the files itself, so nothing is held here.
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
  }
}

void incoming_files_free(gpointer user_data) {
  IncomingFiles* self = static_cast<IncomingFiles*>(user_data);
  stay(self);
  g_clear_object(&self->over);
  // The messenger may outlive the view, and would still call with |self|.
  fl_method_channel_set_method_call_handler(self->channel, nullptr, nullptr,
                                            nullptr);
  g_object_unref(self->channel);
  g_free(self);
}

}  // namespace

void incoming_files_attach(FlView* view) {
  IncomingFiles* self = g_new0(IncomingFiles, 1);
  self->view = GTK_WIDGET(view);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "com.verseles.codewalk/v2-incoming-files", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, call_cb, self,
                                            nullptr);

  // text/uri-list, then the FileTransfer portal where GTK knows it; never
  // plain text, which would take the drag of a selected word.
  gtk_drag_dest_set(self->view, static_cast<GtkDestDefaults>(0), nullptr, 0,
                    GDK_ACTION_COPY);
  gtk_drag_dest_add_uri_targets(self->view);
  g_signal_connect(view, "drag-motion", G_CALLBACK(motion_cb), self);
  g_signal_connect(view, "drag-leave", G_CALLBACK(leave_cb), self);
  g_signal_connect(view, "drag-drop", G_CALLBACK(drop_cb), self);
  g_signal_connect(view, "drag-data-received", G_CALLBACK(received_cb), self);
  g_object_set_data_full(G_OBJECT(view), "incoming-files", self,
                         incoming_files_free);
}
