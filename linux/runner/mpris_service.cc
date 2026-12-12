#include "mpris_service.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <string>

namespace {

constexpr const char* kMprisChannelName = "opentune/mpris";
constexpr const char* kMprisBusName = "org.mpris.MediaPlayer2.opentune";
constexpr const char* kMprisObjectPath = "/org/mpris/MediaPlayer2";
constexpr const char* kPlayerInterfaceName = "org.mpris.MediaPlayer2.Player";
constexpr const char* kPropertiesInterfaceName =
    "org.freedesktop.DBus.Properties";

constexpr double kMinRate = 0.25;
constexpr double kMaxRate = 2.0;

constexpr const char* kIntrospectionXml = R"XML(
<node>
  <interface name="org.mpris.MediaPlayer2">
    <method name="Raise"/>
    <method name="Quit"/>
    <property name="CanQuit" type="b" access="read"/>
    <property name="CanRaise" type="b" access="read"/>
    <property name="CanSetFullscreen" type="b" access="read"/>
    <property name="HasTrackList" type="b" access="read"/>
    <property name="Identity" type="s" access="read"/>
    <property name="DesktopEntry" type="s" access="read"/>
    <property name="SupportedUriSchemes" type="as" access="read"/>
    <property name="SupportedMimeTypes" type="as" access="read"/>
  </interface>
  <interface name="org.mpris.MediaPlayer2.Player">
    <method name="Next"/>
    <method name="Previous"/>
    <method name="Pause"/>
    <method name="PlayPause"/>
    <method name="Stop"/>
    <method name="Play"/>
    <method name="Seek">
      <arg name="Offset" type="x" direction="in"/>
    </method>
    <method name="SetPosition">
      <arg name="TrackId" type="o" direction="in"/>
      <arg name="Position" type="x" direction="in"/>
    </method>
    <method name="OpenUri">
      <arg name="Uri" type="s" direction="in"/>
    </method>
    <signal name="Seeked">
      <arg name="Position" type="x"/>
    </signal>
    <property name="PlaybackStatus" type="s" access="read"/>
    <property name="LoopStatus" type="s" access="readwrite"/>
    <property name="Rate" type="d" access="readwrite"/>
    <property name="Shuffle" type="b" access="readwrite"/>
    <property name="Metadata" type="a{sv}" access="read"/>
    <property name="Volume" type="d" access="readwrite"/>
    <property name="Position" type="x" access="read"/>
    <property name="MinimumRate" type="d" access="read"/>
    <property name="MaximumRate" type="d" access="read"/>
    <property name="CanGoNext" type="b" access="read"/>
    <property name="CanGoPrevious" type="b" access="read"/>
    <property name="CanPlay" type="b" access="read"/>
    <property name="CanPause" type="b" access="read"/>
    <property name="CanSeek" type="b" access="read"/>
    <property name="CanControl" type="b" access="read"/>
  </interface>
</node>
)XML";

}  // namespace

struct _MprisService {
  FlMethodChannel* channel = nullptr;
  GtkWindow* window = nullptr;
  gulong window_destroy_handler = 0;

  GDBusNodeInfo* introspection_data = nullptr;
  GDBusConnection* connection = nullptr;
  guint bus_owner_id = 0;
  guint root_registration_id = 0;
  guint player_registration_id = 0;

  // Player state mirrored from Dart
  bool has_track = false;
  std::string track_id;
  std::string title;
  std::string artist;
  std::string album;
  std::string art_path;
  int64_t duration_us = 0;

  std::string playback_status = "Stopped";  // Playing | Paused | Stopped
  std::string loop_status = "None";         // None | Track | Playlist
  double rate = 1.0;
  double volume = 1.0;
  bool shuffle = false;
  bool can_go_next = false;
  bool can_go_previous = false;

  int64_t position_us = 0;
  int64_t position_updated_monotonic_us = 0;
};

static int64_t compute_current_position_us(const MprisService* self) {
  int64_t pos = self->position_us;
  if (self->playback_status == "Playing" &&
      self->position_updated_monotonic_us > 0) {
    const int64_t elapsed_us =
        g_get_monotonic_time() - self->position_updated_monotonic_us;
    if (elapsed_us > 0) {
      pos += static_cast<int64_t>(std::llround(elapsed_us * self->rate));
    }
  }
  if (pos < 0) pos = 0;
  if (self->duration_us > 0 && pos > self->duration_us) {
    pos = self->duration_us;
  }
  return pos;
}

static GVariant* build_metadata_variant(const MprisService* self) {
  GVariantBuilder builder;
  g_variant_builder_init(&builder, G_VARIANT_TYPE("a{sv}"));

  if (!self->has_track) {
    return g_variant_builder_end(&builder);
  }

  const std::string object_path =
      self->track_id.empty() ? "/org/opentune/track/0" : self->track_id;
  g_variant_builder_add(&builder, "{sv}", "mpris:trackid",
                        g_variant_new_object_path(object_path.c_str()));

  if (self->duration_us > 0) {
    g_variant_builder_add(&builder, "{sv}", "mpris:length",
                          g_variant_new_int64(self->duration_us));
  }

  g_variant_builder_add(&builder, "{sv}", "xesam:title",
                        g_variant_new_string(self->title.c_str()));

  GVariantBuilder artist_builder;
  g_variant_builder_init(&artist_builder, G_VARIANT_TYPE("as"));
  g_variant_builder_add(&artist_builder, "s", self->artist.c_str());
  g_variant_builder_add(&builder, "{sv}", "xesam:artist",
                        g_variant_builder_end(&artist_builder));

  if (!self->album.empty()) {
    g_variant_builder_add(&builder, "{sv}", "xesam:album",
                          g_variant_new_string(self->album.c_str()));
  }

  if (!self->art_path.empty()) {
    g_autofree gchar* uri =
        g_filename_to_uri(self->art_path.c_str(), nullptr, nullptr);
    if (uri != nullptr) {
      g_variant_builder_add(&builder, "{sv}", "mpris:artUrl",
                            g_variant_new_string(uri));
    }
  }

  return g_variant_builder_end(&builder);
}

static void invoke_dart_method(MprisService* self,
                               const char* method,
                               FlValue* args) {
  if (self->channel == nullptr) return;
  fl_method_channel_invoke_method(self->channel, method, args, nullptr, nullptr,
                                  nullptr);
}

// ── org.mpris.MediaPlayer2 ──

static void handle_root_method_call(GDBusConnection* connection,
                                    const gchar* sender,
                                    const gchar* object_path,
                                    const gchar* interface_name,
                                    const gchar* method_name,
                                    GVariant* parameters,
                                    GDBusMethodInvocation* invocation,
                                    gpointer user_data) {
  MprisService* self = static_cast<MprisService*>(user_data);

  if (g_strcmp0(method_name, "Raise") == 0) {
    if (self->window != nullptr) {
      gtk_widget_show(GTK_WIDGET(self->window));
      gtk_window_deiconify(self->window);
      gtk_window_present(self->window);
    }
    g_dbus_method_invocation_return_value(invocation, nullptr);
  } else if (g_strcmp0(method_name, "Quit") == 0) {
    if (self->window != nullptr) {
      gtk_window_close(self->window);
    }
    g_dbus_method_invocation_return_value(invocation, nullptr);
  } else {
    g_dbus_method_invocation_return_error(
        invocation, G_DBUS_ERROR, G_DBUS_ERROR_UNKNOWN_METHOD,
        "Unknown method %s", method_name);
  }
}

static GVariant* handle_root_get_property(GDBusConnection* connection,
                                          const gchar* sender,
                                          const gchar* object_path,
                                          const gchar* interface_name,
                                          const gchar* property_name,
                                          GError** error,
                                          gpointer user_data) {
  if (g_strcmp0(property_name, "CanQuit") == 0) {
    return g_variant_new_boolean(TRUE);
  }
  if (g_strcmp0(property_name, "CanRaise") == 0) {
    return g_variant_new_boolean(TRUE);
  }
  if (g_strcmp0(property_name, "CanSetFullscreen") == 0) {
    return g_variant_new_boolean(FALSE);
  }
  if (g_strcmp0(property_name, "HasTrackList") == 0) {
    return g_variant_new_boolean(FALSE);
  }
  if (g_strcmp0(property_name, "Identity") == 0) {
    return g_variant_new_string("OpenTune");
  }
  if (g_strcmp0(property_name, "DesktopEntry") == 0) {
    return g_variant_new_string("opentune");
  }
  if (g_strcmp0(property_name, "SupportedUriSchemes") == 0) {
    const gchar* schemes[] = {"file", nullptr};
    return g_variant_new_strv(schemes, -1);
  }
  if (g_strcmp0(property_name, "SupportedMimeTypes") == 0) {
    const gchar* mimes[] = {
        "audio/mpeg", "audio/flac", "audio/wav",  "audio/ogg",
        "audio/aac",  "audio/mp4",  "audio/opus", "audio/x-aiff",
        nullptr,
    };
    return g_variant_new_strv(mimes, -1);
  }

  g_set_error(error, G_DBUS_ERROR, G_DBUS_ERROR_UNKNOWN_PROPERTY,
              "Unknown property %s", property_name);
  return nullptr;
}

static const GDBusInterfaceVTable kRootVTable = {
    handle_root_method_call,
    handle_root_get_property,
    nullptr,
    {nullptr},
};

// ── org.mpris.MediaPlayer2.Player ──

static void handle_player_method_call(GDBusConnection* connection,
                                      const gchar* sender,
                                      const gchar* object_path,
                                      const gchar* interface_name,
                                      const gchar* method_name,
                                      GVariant* parameters,
                                      GDBusMethodInvocation* invocation,
                                      gpointer user_data) {
  MprisService* self = static_cast<MprisService*>(user_data);

  if (g_strcmp0(method_name, "Play") == 0) {
    invoke_dart_method(self, "play", nullptr);
  } else if (g_strcmp0(method_name, "Pause") == 0) {
    invoke_dart_method(self, "pause", nullptr);
  } else if (g_strcmp0(method_name, "PlayPause") == 0) {
    invoke_dart_method(self, "playPause", nullptr);
  } else if (g_strcmp0(method_name, "Stop") == 0) {
    invoke_dart_method(self, "stop", nullptr);
  } else if (g_strcmp0(method_name, "Next") == 0) {
    invoke_dart_method(self, "next", nullptr);
  } else if (g_strcmp0(method_name, "Previous") == 0) {
    invoke_dart_method(self, "previous", nullptr);
  } else if (g_strcmp0(method_name, "Seek") == 0) {
    gint64 offset_us = 0;
    g_variant_get(parameters, "(x)", &offset_us);
    g_autoptr(FlValue) args = fl_value_new_map();
    fl_value_set_string_take(args, "offsetUs", fl_value_new_int(offset_us));
    invoke_dart_method(self, "seek", args);
  } else if (g_strcmp0(method_name, "SetPosition") == 0) {
    const gchar* track_id = nullptr;
    gint64 position_us = 0;
    g_variant_get(parameters, "(&ox)", &track_id, &position_us);
    if (self->has_track && track_id != nullptr &&
        self->track_id == std::string(track_id)) {
      g_autoptr(FlValue) args = fl_value_new_map();
      fl_value_set_string_take(args, "positionUs",
                               fl_value_new_int(position_us));
      invoke_dart_method(self, "setPosition", args);
    }
  } else if (g_strcmp0(method_name, "OpenUri") == 0) {
    // Not supported; acknowledge cleanly per spec.
  } else {
    g_dbus_method_invocation_return_error(
        invocation, G_DBUS_ERROR, G_DBUS_ERROR_UNKNOWN_METHOD,
        "Unknown method %s", method_name);
    return;
  }

  g_dbus_method_invocation_return_value(invocation, nullptr);
}

static GVariant* handle_player_get_property(GDBusConnection* connection,
                                            const gchar* sender,
                                            const gchar* object_path,
                                            const gchar* interface_name,
                                            const gchar* property_name,
                                            GError** error,
                                            gpointer user_data) {
  MprisService* self = static_cast<MprisService*>(user_data);

  if (g_strcmp0(property_name, "PlaybackStatus") == 0) {
    return g_variant_new_string(self->playback_status.c_str());
  }
  if (g_strcmp0(property_name, "LoopStatus") == 0) {
    return g_variant_new_string(self->loop_status.c_str());
  }
  if (g_strcmp0(property_name, "Rate") == 0) {
    return g_variant_new_double(self->rate);
  }
  if (g_strcmp0(property_name, "MinimumRate") == 0) {
    return g_variant_new_double(kMinRate);
  }
  if (g_strcmp0(property_name, "MaximumRate") == 0) {
    return g_variant_new_double(kMaxRate);
  }
  if (g_strcmp0(property_name, "Shuffle") == 0) {
    return g_variant_new_boolean(self->shuffle ? TRUE : FALSE);
  }
  if (g_strcmp0(property_name, "Metadata") == 0) {
    return build_metadata_variant(self);
  }
  if (g_strcmp0(property_name, "Volume") == 0) {
    return g_variant_new_double(self->volume);
  }
  if (g_strcmp0(property_name, "Position") == 0) {
    return g_variant_new_int64(compute_current_position_us(self));
  }
  if (g_strcmp0(property_name, "CanGoNext") == 0) {
    return g_variant_new_boolean(self->can_go_next ? TRUE : FALSE);
  }
  if (g_strcmp0(property_name, "CanGoPrevious") == 0) {
    return g_variant_new_boolean(self->can_go_previous ? TRUE : FALSE);
  }
  if (g_strcmp0(property_name, "CanPlay") == 0) {
    return g_variant_new_boolean(self->has_track ? TRUE : FALSE);
  }
  if (g_strcmp0(property_name, "CanPause") == 0) {
    return g_variant_new_boolean(self->has_track ? TRUE : FALSE);
  }
  if (g_strcmp0(property_name, "CanSeek") == 0) {
    return g_variant_new_boolean(self->has_track ? TRUE : FALSE);
  }
  if (g_strcmp0(property_name, "CanControl") == 0) {
    return g_variant_new_boolean(TRUE);
  }

  g_set_error(error, G_DBUS_ERROR, G_DBUS_ERROR_UNKNOWN_PROPERTY,
              "Unknown property %s", property_name);
  return nullptr;
}

static gboolean handle_player_set_property(GDBusConnection* connection,
                                           const gchar* sender,
                                           const gchar* object_path,
                                           const gchar* interface_name,
                                           const gchar* property_name,
                                           GVariant* value,
                                           GError** error,
                                           gpointer user_data) {
  MprisService* self = static_cast<MprisService*>(user_data);

  if (g_strcmp0(property_name, "Volume") == 0) {
    const double vol = std::clamp(g_variant_get_double(value), 0.0, 1.0);
    g_autoptr(FlValue) args = fl_value_new_map();
    fl_value_set_string_take(args, "volume", fl_value_new_float(vol));
    invoke_dart_method(self, "setVolume", args);
    return TRUE;
  }
  if (g_strcmp0(property_name, "Rate") == 0) {
    const double r = std::clamp(g_variant_get_double(value), kMinRate, kMaxRate);
    g_autoptr(FlValue) args = fl_value_new_map();
    fl_value_set_string_take(args, "rate", fl_value_new_float(r));
    invoke_dart_method(self, "setRate", args);
    return TRUE;
  }
  if (g_strcmp0(property_name, "Shuffle") == 0) {
    const bool s = g_variant_get_boolean(value) != FALSE;
    g_autoptr(FlValue) args = fl_value_new_map();
    fl_value_set_string_take(args, "shuffle", fl_value_new_bool(s));
    invoke_dart_method(self, "setShuffle", args);
    return TRUE;
  }
  if (g_strcmp0(property_name, "LoopStatus") == 0) {
    const gchar* status = g_variant_get_string(value, nullptr);
    if (status != nullptr) {
      g_autoptr(FlValue) args = fl_value_new_map();
      fl_value_set_string_take(args, "loopStatus", fl_value_new_string(status));
      invoke_dart_method(self, "setLoopStatus", args);
    }
    return TRUE;
  }

  g_set_error(error, G_DBUS_ERROR, G_DBUS_ERROR_PROPERTY_READ_ONLY,
              "Property %s is not writable", property_name);
  return FALSE;
}

static const GDBusInterfaceVTable kPlayerVTable = {
    handle_player_method_call,
    handle_player_get_property,
    handle_player_set_property,
    {nullptr},
};

// ── D-Bus registration callbacks ──

static void on_bus_acquired(GDBusConnection* connection,
                            const gchar* name,
                            gpointer user_data) {
  MprisService* self = static_cast<MprisService*>(user_data);
  self->connection = G_DBUS_CONNECTION(g_object_ref(connection));

  if (self->introspection_data == nullptr) return;

  g_autoptr(GError) error = nullptr;
  self->root_registration_id = g_dbus_connection_register_object(
      connection, kMprisObjectPath, self->introspection_data->interfaces[0],
      &kRootVTable, self, nullptr, &error);
  if (error != nullptr) {
    g_warning("MPRIS: failed to register root interface: %s", error->message);
    g_clear_error(&error);
  }

  self->player_registration_id = g_dbus_connection_register_object(
      connection, kMprisObjectPath, self->introspection_data->interfaces[1],
      &kPlayerVTable, self, nullptr, &error);
  if (error != nullptr) {
    g_warning("MPRIS: failed to register player interface: %s", error->message);
    g_clear_error(&error);
  }
}

// ── Flutter MethodChannel helpers ──

static std::string get_string_arg(FlValue* map,
                                  const char* key,
                                  const std::string& fallback = "") {
  FlValue* val = fl_value_lookup_string(map, key);
  if (val != nullptr && fl_value_get_type(val) == FL_VALUE_TYPE_STRING) {
    const gchar* s = fl_value_get_string(val);
    return s != nullptr ? std::string(s) : fallback;
  }
  return fallback;
}

static bool get_bool_arg(FlValue* map, const char* key, bool fallback = false) {
  FlValue* val = fl_value_lookup_string(map, key);
  if (val != nullptr && fl_value_get_type(val) == FL_VALUE_TYPE_BOOL) {
    return fl_value_get_bool(val);
  }
  return fallback;
}

static double get_double_arg(FlValue* map,
                             const char* key,
                             double fallback = 0.0) {
  FlValue* val = fl_value_lookup_string(map, key);
  if (val == nullptr) return fallback;
  if (fl_value_get_type(val) == FL_VALUE_TYPE_FLOAT) {
    return fl_value_get_float(val);
  }
  if (fl_value_get_type(val) == FL_VALUE_TYPE_INT) {
    return static_cast<double>(fl_value_get_int(val));
  }
  return fallback;
}

static int64_t get_int64_arg(FlValue* map,
                             const char* key,
                             int64_t fallback = 0) {
  FlValue* val = fl_value_lookup_string(map, key);
  if (val != nullptr && fl_value_get_type(val) == FL_VALUE_TYPE_INT) {
    return fl_value_get_int(val);
  }
  return fallback;
}

static void emit_properties_changed(MprisService* self,
                                    GVariantBuilder* changed_builder) {
  if (self->connection == nullptr) return;
  GVariantBuilder invalidated_builder;
  g_variant_builder_init(&invalidated_builder, G_VARIANT_TYPE("as"));

  g_autoptr(GError) error = nullptr;
  g_dbus_connection_emit_signal(
      self->connection, nullptr, kMprisObjectPath, kPropertiesInterfaceName,
      "PropertiesChanged",
      g_variant_new("(sa{sv}as)", kPlayerInterfaceName, changed_builder,
                    &invalidated_builder),
      &error);
  if (error != nullptr) {
    g_warning("MPRIS: failed to emit PropertiesChanged: %s", error->message);
  }
}

static void emit_seeked_signal(MprisService* self, int64_t position_us) {
  if (self->connection == nullptr) return;
  g_autoptr(GError) error = nullptr;
  g_dbus_connection_emit_signal(self->connection, nullptr, kMprisObjectPath,
                                kPlayerInterfaceName, "Seeked",
                                g_variant_new("(x)", position_us), &error);
  if (error != nullptr) {
    g_warning("MPRIS: failed to emit Seeked: %s", error->message);
  }
}

static void handle_update_state(MprisService* self, FlValue* args) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) return;

  const bool new_has_track = get_bool_arg(args, "hasTrack", false);
  const std::string new_track_id = get_string_arg(args, "trackId");
  const std::string new_title = get_string_arg(args, "title");
  const std::string new_artist = get_string_arg(args, "artist");
  const std::string new_album = get_string_arg(args, "album");
  const std::string new_art_path = get_string_arg(args, "artPath");
  const int64_t new_duration_us = get_int64_arg(args, "durationUs", 0);

  const std::string new_playback_status =
      get_string_arg(args, "playbackStatus", "Stopped");
  const std::string new_loop_status =
      get_string_arg(args, "loopStatus", "None");
  const double new_rate =
      std::clamp(get_double_arg(args, "rate", 1.0), kMinRate, kMaxRate);
  const double new_volume =
      std::clamp(get_double_arg(args, "volume", 1.0), 0.0, 1.0);
  const bool new_shuffle = get_bool_arg(args, "shuffle", false);
  const bool new_can_go_next = get_bool_arg(args, "canGoNext", false);
  const bool new_can_go_previous = get_bool_arg(args, "canGoPrevious", false);
  const int64_t new_position_us = get_int64_arg(args, "positionUs", 0);

  const bool metadata_changed =
      new_has_track != self->has_track || new_track_id != self->track_id ||
      new_title != self->title || new_artist != self->artist ||
      new_album != self->album || new_art_path != self->art_path ||
      new_duration_us != self->duration_us;
  const bool track_availability_changed = new_has_track != self->has_track;
  const bool playback_changed = new_playback_status != self->playback_status;
  const bool loop_changed = new_loop_status != self->loop_status;
  const bool rate_changed = std::abs(new_rate - self->rate) > 1e-6;
  const bool volume_changed = std::abs(new_volume - self->volume) > 1e-6;
  const bool shuffle_changed = new_shuffle != self->shuffle;
  const bool next_changed = new_can_go_next != self->can_go_next;
  const bool prev_changed = new_can_go_previous != self->can_go_previous;

  self->has_track = new_has_track;
  self->track_id = new_track_id;
  self->title = new_title;
  self->artist = new_artist;
  self->album = new_album;
  self->art_path = new_art_path;
  self->duration_us = new_duration_us;
  self->playback_status = new_playback_status;
  self->loop_status = new_loop_status;
  self->rate = new_rate;
  self->volume = new_volume;
  self->shuffle = new_shuffle;
  self->can_go_next = new_can_go_next;
  self->can_go_previous = new_can_go_previous;
  self->position_us = new_position_us;
  self->position_updated_monotonic_us = g_get_monotonic_time();

  const bool any_changed = metadata_changed || track_availability_changed ||
                           playback_changed || loop_changed || rate_changed ||
                           volume_changed || shuffle_changed || next_changed ||
                           prev_changed;
  if (!any_changed || self->connection == nullptr) return;

  GVariantBuilder changed;
  g_variant_builder_init(&changed, G_VARIANT_TYPE("a{sv}"));

  if (playback_changed) {
    g_variant_builder_add(&changed, "{sv}", "PlaybackStatus",
                          g_variant_new_string(self->playback_status.c_str()));
  }
  if (loop_changed) {
    g_variant_builder_add(&changed, "{sv}", "LoopStatus",
                          g_variant_new_string(self->loop_status.c_str()));
  }
  if (rate_changed) {
    g_variant_builder_add(&changed, "{sv}", "Rate",
                          g_variant_new_double(self->rate));
  }
  if (volume_changed) {
    g_variant_builder_add(&changed, "{sv}", "Volume",
                          g_variant_new_double(self->volume));
  }
  if (shuffle_changed) {
    g_variant_builder_add(&changed, "{sv}", "Shuffle",
                          g_variant_new_boolean(self->shuffle ? TRUE : FALSE));
  }
  if (metadata_changed) {
    g_variant_builder_add(&changed, "{sv}", "Metadata",
                          build_metadata_variant(self));
  }
  if (track_availability_changed) {
    const gboolean avail = self->has_track ? TRUE : FALSE;
    g_variant_builder_add(&changed, "{sv}", "CanPlay",
                          g_variant_new_boolean(avail));
    g_variant_builder_add(&changed, "{sv}", "CanPause",
                          g_variant_new_boolean(avail));
    g_variant_builder_add(&changed, "{sv}", "CanSeek",
                          g_variant_new_boolean(avail));
  }
  if (next_changed) {
    g_variant_builder_add(
        &changed, "{sv}", "CanGoNext",
        g_variant_new_boolean(self->can_go_next ? TRUE : FALSE));
  }
  if (prev_changed) {
    g_variant_builder_add(
        &changed, "{sv}", "CanGoPrevious",
        g_variant_new_boolean(self->can_go_previous ? TRUE : FALSE));
  }

  emit_properties_changed(self, &changed);
}

static void handle_method_call_from_dart(FlMethodChannel* channel,
                                         FlMethodCall* method_call,
                                         gpointer user_data) {
  MprisService* self = static_cast<MprisService*>(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);

  g_autoptr(FlMethodResponse) response = nullptr;

  if (g_strcmp0(method, "updateState") == 0) {
    handle_update_state(self, args);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "emitSeeked") == 0) {
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      const int64_t pos_us = get_int64_arg(args, "positionUs", 0);
      self->position_us = pos_us;
      self->position_updated_monotonic_us = g_get_monotonic_time();
      emit_seeked_signal(self, pos_us);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  fl_method_call_respond(method_call, response, nullptr);
}

static void on_window_destroyed(GtkWidget* widget, gpointer user_data) {
  MprisService* self = static_cast<MprisService*>(user_data);
  self->window = nullptr;
  self->window_destroy_handler = 0;
}

MprisService* mpris_service_new(FlView* view, GtkWindow* window) {
  MprisService* self = new MprisService();
  self->window = window;

  if (window != nullptr) {
    self->window_destroy_handler = g_signal_connect(
        window, "destroy", G_CALLBACK(on_window_destroyed), self);
  }

  g_autoptr(GError) error = nullptr;
  self->introspection_data =
      g_dbus_node_info_new_for_xml(kIntrospectionXml, &error);
  if (error != nullptr) {
    g_warning("MPRIS: failed to parse introspection XML: %s", error->message);
    g_clear_error(&error);
  }

  FlEngine* engine = fl_view_get_engine(view);
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel = fl_method_channel_new(messenger, kMprisChannelName,
                                        FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->channel, handle_method_call_from_dart, self, nullptr);

  self->bus_owner_id = g_bus_own_name(
      G_BUS_TYPE_SESSION, kMprisBusName, G_BUS_NAME_OWNER_FLAGS_NONE,
      on_bus_acquired, nullptr, nullptr, self, nullptr);

  return self;
}

void mpris_service_free(MprisService* self) {
  if (self == nullptr) return;

  if (self->window != nullptr && self->window_destroy_handler != 0) {
    g_signal_handler_disconnect(self->window, self->window_destroy_handler);
    self->window_destroy_handler = 0;
  }
  self->window = nullptr;

  if (self->channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->channel, nullptr, nullptr,
                                              nullptr);
    g_clear_object(&self->channel);
  }

  if (self->connection != nullptr) {
    if (self->player_registration_id != 0) {
      g_dbus_connection_unregister_object(self->connection,
                                          self->player_registration_id);
      self->player_registration_id = 0;
    }
    if (self->root_registration_id != 0) {
      g_dbus_connection_unregister_object(self->connection,
                                          self->root_registration_id);
      self->root_registration_id = 0;
    }
    g_clear_object(&self->connection);
  }

  if (self->bus_owner_id != 0) {
    g_bus_unown_name(self->bus_owner_id);
    self->bus_owner_id = 0;
  }

  g_clear_pointer(&self->introspection_data, g_dbus_node_info_unref);

  delete self;
}
