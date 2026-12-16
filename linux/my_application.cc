#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif
#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/gdkwayland.h>
#endif

#include "flutter/generated_plugin_registrant.h"
#include <glib.h>
#include <stdlib.h>
#include <string.h>
#include <flutter_linux/fl_method_channel.h>
#include <flutter_linux/fl_method_response.h>
#include <flutter_linux/fl_standard_method_codec.h>

// Percorsi di file inviati all'app mentre era già in esecuzione (es. tramite
// "Apri con" dal desktop o un secondo processo avviato con %F). GApplication,
// configurata come single-instance con G_APPLICATION_HANDLES_OPEN, inoltra
// automaticamente questi file all'istanza attiva via DBus (segnale ::open).
// Qui li accumuliamo e li spediamo a Dart sia tramite un evento push
// ("onFilesOpened") sia tramite una query ("getPendingFiles"), così nessun
// file si perde se arriva prima che Flutter registri il listener.
typedef struct {
  char** paths;   // array NULL-terminated di percorsi assoluti
  int count;
} PendingFiles;

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  FlMethodChannel* method_channel;
  PendingFiles pending_files;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static void pending_files_clear(MyApplication* self) {
  g_strfreev(self->pending_files.paths);
  self->pending_files.paths = nullptr;
  self->pending_files.count = 0;
}

// Concatena i nuovi percorsi a quelli già pendenti (senza duplicati).
static void pending_files_append(MyApplication* self, char** new_paths) {
  if (new_paths == nullptr) return;
  for (int i = 0; new_paths[i] != nullptr; i++) {
    const char* path = new_paths[i];
    bool duplicate = false;
    for (int j = 0; j < self->pending_files.count; j++) {
      if (g_strcmp0(self->pending_files.paths[j], path) == 0) {
        duplicate = true;
        break;
      }
    }
    if (!duplicate && g_path_is_absolute(path)) {
      char** new_array = g_malloc_n((self->pending_files.count + 2), sizeof(char*));
      for (int j = 0; j < self->pending_files.count; j++) {
        new_array[j] = self->pending_files.paths[j];
      }
      new_array[self->pending_files.count] = g_strdup(path);
      new_array[self->pending_files.count + 1] = nullptr;
      g_free(self->pending_files.paths);
      self->pending_files.paths = new_array;
      self->pending_files.count++;
    }
  }
}

// Costruisce una FlValue con la lista dei percorsi pendenti.
static FlValue* pending_files_to_value(MyApplication* self) {
  g_autoptr(FlValue) result = fl_value_new_list();
  for (int i = 0; i < self->pending_files.count; i++) {
    fl_value_append_take(result, fl_value_new_string(self->pending_files.paths[i]));
  }
  return g_steal_pointer(&result);
}

// Emette l'evento "onFilesOpened" verso Dart con i percorsi pendenti. Il lato
// Dart lo raccoglie con setMethodCallHandler su "com.videoconverterpro/args".
static void pending_files_notify_dart(MyApplication* self) {
  if (self->pending_files.count <= 0 || self->method_channel == nullptr) return;

  g_autoptr(FlValue) files = pending_files_to_value(self);
  fl_method_channel_invoke_method(
      self->method_channel, "onFilesOpened", files, nullptr, nullptr, nullptr);
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  
  // Fix per Wayland: forza X11 se disponibile per evitare freeze
  const char* gdk_backend = g_getenv("GDK_BACKEND");
  if (gdk_backend == nullptr || strcmp(gdk_backend, "x11") != 0) {
    const char* wayland_display = g_getenv("WAYLAND_DISPLAY");
    const char* display = g_getenv("DISPLAY");
    
    // Se siamo su Wayland e X11 è disponibile, forza X11
    if (wayland_display != nullptr && display != nullptr) {
      g_setenv("GDK_BACKEND", "x11", TRUE);
      g_warning("Wayland detected. Forcing X11 backend for stability.");
    }
  }
  
  // Fix per NVIDIA drivers 580/590: applica variabili d'ambiente se non già impostate
  if (g_getenv("__GL_SYNC_TO_VBLANK") == nullptr) {
    g_setenv("__GL_SYNC_TO_VBLANK", "0", FALSE);
  }
  if (g_getenv("__GL_THREADED_OPTIMIZATIONS") == nullptr) {
    g_setenv("__GL_THREADED_OPTIMIZATIONS", "0", FALSE);
  }
  if (g_getenv("__GL_ALLOW_UNOFFICIAL_PROTOCOL") == nullptr) {
    g_setenv("__GL_ALLOW_UNOFFICIAL_PROTOCOL", "0", FALSE);
  }
  if (g_getenv("LIBGL_ALWAYS_INDIRECT") == nullptr) {
    g_setenv("LIBGL_ALWAYS_INDIRECT", "1", FALSE);
  }
  if (g_getenv("MESA_GL_VERSION_OVERRIDE") == nullptr) {
    g_setenv("MESA_GL_VERSION_OVERRIDE", "3.3", FALSE);
  }
  
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Use a header bar when running in GNOME as this is the common style used by
  // GNOME applications. See:
  // https://developer.gnome.org/hig/stable/header-bars.html.en
  GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
  gtk_widget_show(GTK_WIDGET(header_bar));
  gtk_header_bar_set_title(header_bar, "FE Media Converter");
  gtk_header_bar_set_show_close_button(header_bar, TRUE);
  gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));

  gtk_window_set_default_size(window, 1280, 720);
  gtk_widget_show(GTK_WIDGET(window));

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  // Register method channel for command line arguments
  // IMPORTANTE: Registra il channel PRIMA di mostrare la view per assicurarsi che sia disponibile
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->method_channel = fl_method_channel_new(
      fl_plugin_registry_get_messenger(FL_PLUGIN_REGISTRY(view)),
      "com.videoconverterpro/args",
      FL_METHOD_CODEC(codec));
  
  fl_method_channel_set_method_call_handler(
      self->method_channel,
      [](FlMethodChannel* channel, const gchar* method, FlValue* args,
         gpointer user_data) -> FlMethodResponse* {
        MyApplication* self = MY_APPLICATION(user_data);
        
        if (g_strcmp0(method, "getCommandLineArguments") == 0) {
          g_autoptr(FlValue) result = fl_value_new_list();
          if (self->dart_entrypoint_arguments != nullptr) {
            g_warning("Passing %d command line arguments to Flutter", 
                     g_strv_length(self->dart_entrypoint_arguments));
            for (int i = 0; self->dart_entrypoint_arguments[i] != nullptr; i++) {
              g_warning("Argument %d: %s", i, self->dart_entrypoint_arguments[i]);
              fl_value_append_take(result, fl_value_new_string(self->dart_entrypoint_arguments[i]));
            }
          } else {
            g_warning("No command line arguments available");
          }
          return fl_method_success_response_new(result);
        }

        if (g_strcmp0(method, "getPendingFiles") == 0) {
          // Fallback: restituisce i file arrivati via "open" ma non ancora
          // consumati da Dart (utile se il listener push era tardi).
          return fl_method_success_response_new(pending_files_to_value(self));
        }
        
        return fl_method_not_implemented_response_new();
      },
      self, nullptr);
  
  g_warning("Method channel 'com.videoconverterpro/args' registered");

  // Se file erano arrivati prima che il canale fosse pronto (es. launch con
  // argv in una corsa critica), inviali ora a Dart come evento push; il lato
  // Dart li raccoglie con setMethodCallHandler su "onFilesOpened".
  if (self->pending_files.count > 0) {
    pending_files_notify_dart(self);
  }

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application, gchar*** arguments, int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
     g_warning("Failed to register: %s", error->message);
     *exit_status = 1;
     return TRUE;
  }

  // Se un'istanza primaria esiste già, la registrazione ha appena inoltrato
  // i file via DBus (segnale ::open sull'istanza attiva): NON chiamare activate
  // localmente, altrimenti si creerebbe una seconda finestra/motore Flutter
  // nell'app già aperta. Activate va chiamato solo quando siamo il processo
  // primario.
  if (!g_application_get_is_remote(application)) {
    g_application_activate(application);
  }
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::open. Viene chiamato quando un processo aggiuntivo
// (avviato con file come argv) si inoltra all'istanza già in esecuzione: i
// percorsi vengono accumulati e notificati a Dart in tempo reale. In caso di
// lancio singolo il processo primario riceve invece gli argomenti direttamente
// via local_command_line, quindi qui non si fa nulla di diverso se la view
// non è ancora creata (il canale verrà gestito da activate).
static void my_application_open(GApplication* application, GFile** files, gsize n_files,
                                const gchar* hint) {
  MyApplication* self = MY_APPLICATION(application);

  char** paths = g_new0(char*, n_files + 1);
  for (gsize i = 0; i < n_files; i++) {
    paths[i] = g_file_get_uri(files[i]);
    // La URI "file://..." viene normalizzata in percorso locale sul lato Dart,
    // quindi la passiamo così com'è.
  }

  g_warning("Ricevuti %lu file via open: forwards all'istanza in esecuzione", (unsigned long)n_files);
  pending_files_append(self, paths);
  g_strfreev(paths);

  // Se Flutter è già pronto, notifica immediatamente; altrimenti i file restano
  // pendenti e verranno inviati alla prima query/register del canale.
  if (self->method_channel != nullptr) {
    pending_files_notify_dart(self);
  }
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  pending_files_clear(self);
  g_clear_object(&self->method_channel);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line = my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->open = my_application_open;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID,
                                     // Single-instance + HANDLES_OPEN: i file
                                     // inviati da un secondo processo (es.
                                     // "Apri con" da Dolphin/Plasma) vengono
                                     // inoltrati all'istanza gia' attiva via
                                     // DBus invece di creare un processo
                                     // fantasma che non passa nulla a Flutter.
                                     "flags", G_APPLICATION_HANDLES_OPEN,
                                     nullptr));
}