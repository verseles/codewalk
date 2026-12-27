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
  // Also counts the pastes.
  gint last_drop;
  // What each paste looked at holds, by its number, until it is released.
  GHashTable* pastes;
  GtkClipboard* clipboard;
  // How often the clipboard changed, and the handler that counts it.
  gint64 changes;
  gulong counting;
  // The view is being destroyed: what still comes is for nobody.
  gboolean gone;
};

// The pictures a clipboard may offer, the best first; Dart makes PNG of the
// last. No TIFF: GTK's own apps offer PNG beside it.
const gchar* const kPictures[] = {"image/png", "image/jpeg", "image/gif",
                                  "image/webp", "image/bmp"};

// The most bytes of a picture; keep in step with maxAttachmentFileBytes and
// maxBitmapBytes.
constexpr gint kMaxFileBytes = 100 * 1024 * 1024;
constexpr gint kMaxBitmapBytes = 64 * 1000 * 1000 * 4 + 64 * 1024;

// One look at the clipboard on its way, which keeps the view, and so |self|.
struct Paste {
  IncomingFiles* self;
  GtkWidget* view;
  FlMethodCall* call;
  gboolean has_text;
  const gchar* picture;
  FlValue* files;
  // The clipboard's count of changes at the gesture.
  gint64 change;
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

void paste_free(Paste* paste) {
  g_clear_pointer(&paste->files, fl_value_unref);
  g_object_unref(paste->call);
  g_object_unref(paste->view);
  g_free(paste);
}

// Whether the look goes on, asked whenever the clipboard answered it. If not
// it ends here: with nobody to tell, or refused when another copy came in
// between, which is not what was pasted.
gboolean paste_goes_on(Paste* paste) {
  IncomingFiles* self = paste->self;
  if (!self->gone && paste->change == self->changes) return TRUE;
  if (!self->gone) {
    g_autoptr(FlValue) answer = fl_value_new_map();
    g_autoptr(FlValue) refused = fl_value_new_list();
    fl_value_append_take(refused, fl_value_new_string("unreadable"));
    fl_value_set_string(answer, "refused", refused);
    fl_method_call_respond_success(paste->call, answer, nullptr);
  }
  paste_free(paste);
  return FALSE;
}

// Answers Dart with what the clipboard holds besides text, or nothing.
void paste_answer(Paste* paste, const gchar* text) {
  IncomingFiles* self = paste->self;
  FlValue* files =
      paste->files == nullptr ? nullptr
                              : fl_value_lookup_string(paste->files, "files");
  const size_t count = files == nullptr ? 0 : fl_value_get_length(files);
  if (count == 0 && paste->picture == nullptr) {
    fl_method_call_respond_success(paste->call, nullptr, nullptr);
    paste_free(paste);
    return;
  }
  const gint id = ++self->last_drop;
  g_autoptr(FlValue) answer = fl_value_new_map();
  g_autoptr(FlValue) names = fl_value_new_list();
  for (size_t i = 0; i < count; i++) {
    fl_value_append(names, fl_value_lookup_string(
                               fl_value_get_list_value(files, i), "path"));
  }
  fl_value_set_string_take(answer, "id", fl_value_new_int(id));
  if (text != nullptr) {
    fl_value_set_string_take(answer, "text", fl_value_new_string(text));
  }
  fl_value_set_string(answer, "names", names);
  fl_value_set_string_take(answer, "files", fl_value_new_bool(count > 0));
  fl_value_set_string_take(answer, "image", fl_value_new_bool(count == 0));
  if (count > 0) {
    g_hash_table_insert(self->pastes, GINT_TO_POINTER(id),
                        fl_value_ref(paste->files));
  } else {
    FlValue* held = fl_value_new_map();
    fl_value_set_string_take(held, "picture",
                             fl_value_new_string(paste->picture));
    fl_value_set_string_take(held, "change", fl_value_new_int(paste->change));
    g_hash_table_insert(self->pastes, GINT_TO_POINTER(id), held);
  }
  fl_method_call_respond_success(paste->call, answer, nullptr);
  paste_free(paste);
}

void paste_text_cb(GtkClipboard* clipboard, const gchar* text,
                   gpointer user_data) {
  Paste* paste = static_cast<Paste*>(user_data);
  if (paste_goes_on(paste)) paste_answer(paste, text);
}

void paste_text(GtkClipboard* clipboard, Paste* paste) {
  if (paste->has_text) {
    gtk_clipboard_request_text(clipboard, paste_text_cb, paste);
  } else {
    paste_answer(paste, nullptr);
  }
}

void paste_files_cb(GtkClipboard* clipboard, GtkSelectionData* data,
                    gpointer user_data) {
  Paste* paste = static_cast<Paste*>(user_data);
  if (!paste_goes_on(paste)) return;
  paste->files = read_files(data);
  paste_text(clipboard, paste);
}

void paste_targets_cb(GtkClipboard* clipboard, GdkAtom* targets, gint count,
                      gpointer user_data) {
  Paste* paste = static_cast<Paste*>(user_data);
  if (!paste_goes_on(paste)) return;
  if (targets == nullptr) count = 0;
  GdkAtom files = GDK_NONE;
  for (gint i = 0; i < count; i++) {
    if (targets[i] == gdk_atom_intern_static_string("text/uri-list")) {
      files = targets[i];
      break;
    }
    if (files == GDK_NONE && gtk_targets_include_uri(&targets[i], 1)) {
      files = targets[i];
    }
  }
  for (const gchar* picture : kPictures) {
    for (gint i = 0; i < count && paste->picture == nullptr; i++) {
      if (targets[i] == gdk_atom_intern_static_string(picture)) {
        paste->picture = picture;
      }
    }
  }
  if (files == GDK_NONE && paste->picture == nullptr) {
    paste_answer(paste, nullptr);
    return;
  }
  paste->has_text = gtk_targets_include_text(targets, count);
  if (files != GDK_NONE) {
    gtk_clipboard_request_contents(clipboard, files, paste_files_cb, paste);
  } else {
    paste_text(clipboard, paste);
  }
}

// A picture on its way, whose number |call| carries.
void picture_cb(GtkClipboard* clipboard, GtkSelectionData* data,
                gpointer user_data) {
  Paste* paste = static_cast<Paste*>(user_data);
  if (paste->self->gone) {
    paste_free(paste);
    return;
  }
  g_autoptr(FlValue) value = fl_value_new_map();
  g_autoptr(FlValue) files = fl_value_new_list();
  g_autoptr(FlValue) refused = fl_value_new_list();
  const gint length = gtk_selection_data_get_length(data);
  const gint most = g_strcmp0(paste->picture, "image/bmp") == 0
                        ? kMaxBitmapBytes
                        : kMaxFileBytes;
  // Another copy came in between: it is not what was pasted.
  if (length > 0 && paste->change == paste->self->changes) {
    g_autoptr(FlValue) file = fl_value_new_map();
    fl_value_set_string_take(file, "mime", fl_value_new_string(paste->picture));
    if (length > most) {
      // Dart refuses it for its size.
      fl_value_set_string_take(file, "size", fl_value_new_int(length));
    } else {
      fl_value_set_string_take(
          file, "bytes",
          fl_value_new_uint8_list(gtk_selection_data_get_data(data), length));
    }
    fl_value_append(files, file);
  } else {
    fl_value_append_take(refused, fl_value_new_string("unreadable"));
  }
  fl_value_set_string(value, "id", fl_method_call_get_args(paste->call));
  fl_value_set_string(value, "files", files);
  fl_value_set_string(value, "refused", refused);
  tell(paste->self, "files", value);
  paste_free(paste);
}

// Sends Dart the files of the paste |call| names.
void attach(IncomingFiles* self, FlMethodCall* call) {
  FlValue* id = fl_method_call_get_args(call);
  FlValue* held =
      fl_value_get_type(id) != FL_VALUE_TYPE_INT
          ? nullptr
          : static_cast<FlValue*>(g_hash_table_lookup(
                self->pastes, GINT_TO_POINTER(fl_value_get_int(id))));
  if (held == nullptr) {
    fl_method_call_respond_error(call, "gone", nullptr, nullptr, nullptr);
    return;
  }
  FlValue* kind = fl_value_lookup_string(held, "picture");
  if (kind == nullptr) {
    fl_value_set_string(held, "id", id);
    tell(self, "files", held);
  } else {
    Paste* paste = g_new0(Paste, 1);
    paste->self = self;
    paste->view = GTK_WIDGET(g_object_ref(self->view));
    paste->call = FL_METHOD_CALL(g_object_ref(call));
    paste->change =
        fl_value_get_int(fl_value_lookup_string(held, "change"));
    for (const gchar* picture : kPictures) {
      if (g_strcmp0(picture, fl_value_get_string(kind)) == 0) {
        paste->picture = picture;
      }
    }
    gtk_clipboard_request_contents(
        self->clipboard, gdk_atom_intern_static_string(paste->picture),
        picture_cb, paste);
  }
  fl_method_call_respond_success(call, nullptr, nullptr);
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
    // Dart reads the files itself, so only what a paste holds ends here.
    FlValue* id = fl_method_call_get_args(call);
    if (fl_value_get_type(id) == FL_VALUE_TYPE_INT) {
      g_hash_table_remove(self->pastes,
                          GINT_TO_POINTER(fl_value_get_int(id)));
    }
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (g_strcmp0(method, "clipboard") == 0) {
    Paste* paste = g_new0(Paste, 1);
    paste->self = self;
    paste->view = GTK_WIDGET(g_object_ref(self->view));
    paste->call = FL_METHOD_CALL(g_object_ref(call));
    paste->change = self->changes;
    gtk_clipboard_request_targets(self->clipboard, paste_targets_cb, paste);
  } else if (g_strcmp0(method, "attach") == 0) {
    attach(self, call);
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
  }
}

void changed_cb(GtkClipboard* clipboard, GdkEvent* event, gpointer user_data) {
  static_cast<IncomingFiles*>(user_data)->changes++;
}

// The window closes. A request to the clipboard may still keep the view, and
// so |self|, but the engine that would hear of it is ending.
void destroy_cb(GtkWidget* widget, gpointer user_data) {
  IncomingFiles* self = static_cast<IncomingFiles*>(user_data);
  self->gone = TRUE;
  stay(self);
  g_hash_table_remove_all(self->pastes);
  g_clear_signal_handler(&self->counting, self->clipboard);
  // The messenger may outlive the view, and would still call with |self|.
  fl_method_channel_set_method_call_handler(self->channel, nullptr, nullptr,
                                            nullptr);
}

void incoming_files_free(gpointer user_data) {
  IncomingFiles* self = static_cast<IncomingFiles*>(user_data);
  destroy_cb(nullptr, self);
  g_clear_object(&self->over);
  g_hash_table_unref(self->pastes);
  g_object_unref(self->channel);
  g_free(self);
}

}  // namespace

void incoming_files_attach(FlView* view) {
  IncomingFiles* self = g_new0(IncomingFiles, 1);
  self->view = GTK_WIDGET(view);
  self->pastes = g_hash_table_new_full(
      nullptr, nullptr, nullptr,
      [](gpointer value) { fl_value_unref(static_cast<FlValue*>(value)); });
  self->clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  self->counting = g_signal_connect(self->clipboard, "owner-change",
                                    G_CALLBACK(changed_cb), self);
  g_signal_connect(view, "destroy", G_CALLBACK(destroy_cb), self);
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
