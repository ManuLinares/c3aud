module tray::linux @feat(LINUX) @link("dbus-1");
import std;

const int DBUS_BUS_SESSION = 0;

const uint DBUS_NAME_FLAG_DO_NOT_QUEUE = 0x4;

const int DBUS_MESSAGE_TYPE_METHOD_CALL = 1;
const int DBUS_MESSAGE_TYPE_SIGNAL      = 4;

constdef DBusType : CInt
{
	BYTE        = 'y',
	BOOLEAN     = 'b',
	INT16       = 'n',
	UINT16      = 'q',
	INT32       = 'i',
	UINT32      = 'u',
	INT64       = 'x',
	UINT64      = 't',
	DOUBLE      = 'd',
	STRING      = 's',
	OBJECT_PATH = 'o',
	SIGNATURE   = 'g',
	ARRAY       = 'a',
	VARIANT     = 'v',
	STRUCT      = 'r',
	DICT_ENTRY  = 'e',
}

struct DBusConnection { void* _opaque; }
struct DBusMessage { void* _opaque; }

struct DBusError
{
	char* name;
	char* message;
	bitstruct : uint
	{
		bool dummy1 : 0;
		bool dummy2 : 1;
		bool dummy3 : 2;
		bool dummy4 : 3;
		bool dummy5 : 4;
	}
	void* padding1;
}

struct DBusMessageIter
{
	void* dummy1;
	void* dummy2;
	uint dummy3;
	int dummy4;
	int dummy5;
	int dummy6;
	int dummy7;
	int dummy8;
	int dummy9;
	int dummy10;
	int dummy11;
	int pad1;
	void* pad2;
	void* pad3;
}

extern fn void dbus_error_init(DBusError* error);
extern fn void dbus_error_free(DBusError* error);

extern fn DBusConnection* dbus_bus_get_private(int type, DBusError* error);
extern fn int dbus_bus_request_name(DBusConnection* connection, ZString name, uint flags, DBusError* error);
extern fn void dbus_bus_add_match(DBusConnection* connection, ZString rule, DBusError* error);

extern fn int dbus_connection_get_unix_fd(DBusConnection* connection, int* fd);
extern fn uint dbus_connection_read_write(DBusConnection* connection, int timeout_milliseconds);
extern fn DBusMessage* dbus_connection_pop_message(DBusConnection* connection);
extern fn bool dbus_connection_send(DBusConnection* connection, DBusMessage* message, uint* client_serial);
extern fn DBusMessage* dbus_connection_send_with_reply_and_block(DBusConnection* connection, DBusMessage* message, int timeout_milliseconds, DBusError* error);
extern fn void dbus_connection_flush(DBusConnection* connection);
extern fn void dbus_connection_close(DBusConnection* connection);
extern fn void dbus_connection_unref(DBusConnection* connection);

extern fn DBusMessage* dbus_message_new_signal(ZString path, ZString iface, ZString name);
extern fn DBusMessage* dbus_message_new_method_call(ZString destination, ZString path, ZString iface, ZString method);
extern fn DBusMessage* dbus_message_new_method_return(DBusMessage* method_call);
extern fn DBusMessage* dbus_message_new_error(DBusMessage* reply_to, ZString error_name, ZString error_message);
extern fn void dbus_message_unref(DBusMessage* message);

extern fn int dbus_message_get_type(DBusMessage* message);
extern fn ZString dbus_message_get_path(DBusMessage* message);
extern fn ZString dbus_message_get_interface(DBusMessage* message);
extern fn ZString dbus_message_get_member(DBusMessage* message);

extern fn bool dbus_message_iter_init(DBusMessage* message, DBusMessageIter* iter);
extern fn void dbus_message_iter_init_append(DBusMessage* message, DBusMessageIter* iter);
extern fn DBusType dbus_message_iter_get_arg_type(DBusMessageIter* iter);
extern fn void dbus_message_iter_get_basic(DBusMessageIter* iter, void* value);
extern fn bool dbus_message_iter_next(DBusMessageIter* iter);
extern fn void dbus_message_iter_recurse(DBusMessageIter* iter, DBusMessageIter* sub);
extern fn bool dbus_message_iter_append_basic(DBusMessageIter* iter, DBusType type, void* value);
extern fn bool dbus_message_iter_append_fixed_array(DBusMessageIter* iter, DBusType type, void* value, int n_elements);
extern fn bool dbus_message_iter_open_container(DBusMessageIter* iter, DBusType type, char* contained_signature, DBusMessageIter* sub);
extern fn bool dbus_message_iter_close_container(DBusMessageIter* iter, DBusMessageIter* sub);

extern fn uint dbus_threads_init_default();

struct State
{
	DBusConnection* conn;
	Thread thread;
	bool running;

	int icon_w;
	int icon_h;
	char[] icon_argb;
}

State state;

macro void @with_container(DBusMessageIter* parent, DBusType type, char* sig; @body(DBusMessageIter* sub))
{
	DBusMessageIter sub;
	dbus_message_iter_open_container(parent, type, sig, &sub);
	@body(&sub);
	dbus_message_iter_close_container(parent, &sub);
}

macro void @with_dict_entry(DBusMessageIter* dict, ZString key, char* sig; @body(DBusMessageIter* v))
{
	@with_container(dict, DICT_ENTRY, null; entry) {
		dbus_message_iter_append_basic(entry, STRING, &key);
		@with_container(entry, VARIANT, sig; v_sub) {
			@body(v_sub);
		};
	};
}

macro void @reply(DBusConnection* conn, DBusMessage* msg; @body(DBusMessageIter* iter))
{
	if (DBusMessage* reply = dbus_message_new_method_return(msg))
	{
		DBusMessageIter iter;
		dbus_message_iter_init_append(reply, &iter);
		@body(&iter);
		dbus_connection_send(conn, reply, null);
		dbus_message_unref(reply);
	}
}

fn void send_empty_reply(DBusConnection* conn, DBusMessage* msg)
{
	@reply(conn, msg; iter) {};
}

fn void send_error_reply(DBusConnection* conn, DBusMessage* msg, ZString name, ZString message)
{
	if (DBusMessage* err = dbus_message_new_error(msg, name, message))
	{
		dbus_connection_send(conn, err, null);
		dbus_message_unref(err);
	}
}

fn void append_string(DBusMessageIter* iter, ZString value) => dbus_message_iter_append_basic(iter, STRING, &value);
fn void append_int(DBusMessageIter* iter, int value) => dbus_message_iter_append_basic(iter, INT32, &value);
fn void append_uint(DBusMessageIter* iter, uint value) => dbus_message_iter_append_basic(iter, UINT32, &value);

fn void append_bool(DBusMessageIter* iter, bool value)
{
	uint dbus_bool = value ? 1 : 0;
	dbus_message_iter_append_basic(iter, BOOLEAN, &dbus_bool);
}

fn void append_string_variant(DBusMessageIter* iter, ZString value)
{
	@with_container(iter, VARIANT, "s"; variant) { append_string(variant, value); };
}

fn void append_string_entry(DBusMessageIter* dict, ZString key, ZString value)
{
	@with_dict_entry(dict, key, "s"; variant) { append_string(variant, value); };
}

fn void append_bool_entry(DBusMessageIter* dict, ZString key, bool value)
{
	@with_dict_entry(dict, key, "b"; variant) { append_bool(variant, value); };
}

fn void append_empty_pixmap_array(DBusMessageIter* iter)
{
	@with_container(iter, ARRAY, "(iiay)"; arr) {};
}

fn void append_icon_pixmap(DBusMessageIter* iter)
{
	@with_container(iter, ARRAY, "(iiay)"; arr) {
		char* pixels = state.icon_argb;
		@with_container(arr, STRUCT, null; pixmap) {
			append_int(pixmap, state.icon_w);
			append_int(pixmap, state.icon_h);
			@with_container(pixmap, ARRAY, "y"; bytes) {
				dbus_message_iter_append_fixed_array(bytes, BYTE, &pixels, state.icon_argb.len);
			};
		};
	};
}

fn void append_tooltip(DBusMessageIter* iter)
{
	@with_container(iter, STRUCT, null; tooltip) {
		append_string(tooltip, "");
		append_empty_pixmap_array(tooltip);
		tray::shared.lock.lock();
		defer tray::shared.lock.unlock();
		append_string(tooltip, tray::shared.title);
		append_string(tooltip, tray::shared.desc);
	};
}

const ZString[*] ITEM_PROPERTIES = {
	"Category", "Id", "Title", "Status", "WindowId", "IconThemePath", "ItemIsMenu", "Menu",
	"IconName", "IconPixmap", "OverlayIconName", "OverlayIconPixmap",
	"AttentionIconName", "AttentionIconPixmap", "AttentionMovieName", "ToolTip"
};

<*
 Appends the value of a StatusNotifierItem property as a variant.

 @param [&in] name
 @return "False if there is no such property"
*>
fn bool append_item_property(DBusMessageIter* iter, ZString name)
{
	switch (name.str_view())
	{
		case "Category":
			append_string_variant(iter, "ApplicationStatus");
		case "Id":
		case "Title":
		case "IconName":
			append_string_variant(iter, tray::APP_NAME);
		case "Status":
			append_string_variant(iter, "Active");
		case "WindowId":
			@with_container(iter, VARIANT, "i"; variant) { append_int(variant, 0); };
		case "IconThemePath":
		case "OverlayIconName":
		case "AttentionIconName":
		case "AttentionMovieName":
			append_string_variant(iter, "");
		case "ItemIsMenu":
			@with_container(iter, VARIANT, "b"; variant) { append_bool(variant, false); };
		case "Menu":
			@with_container(iter, VARIANT, "o"; variant) {
				ZString path = "/menu";
				dbus_message_iter_append_basic(variant, OBJECT_PATH, &path);
			};
		case "IconPixmap":
			@with_container(iter, VARIANT, "a(iiay)"; variant) { append_icon_pixmap(variant); };
		case "OverlayIconPixmap":
		case "AttentionIconPixmap":
			@with_container(iter, VARIANT, "a(iiay)"; variant) { append_empty_pixmap_array(variant); };
		case "ToolTip":
			@with_container(iter, VARIANT, "(sa(iiay)ss)"; variant) { append_tooltip(variant); };
		default:
			return false;
	}
	return true;
}

enum MenuItem : (ZString label, ZString icon_name, TrayAction action)
{
	PLAY_PAUSE { "Play/Pause", "media-playback-start", TOGGLE_PLAYBACK },
	PREVIOUS   { "Previous",   "media-skip-backward",  PREV_TRACK },
	NEXT       { "Next",       "media-skip-forward",   NEXT_TRACK },
	SEPARATOR  { "",           "",                     NONE },
	QUIT       { "Quit",       "application-exit",     QUIT },
}

const int MENU_ROOT_ID = 0;

fn int MenuItem.id(self) => self.ordinal + 1;

fn void append_menu_item_properties(DBusMessageIter* iter, MenuItem item)
{
	@with_container(iter, ARRAY, "{sv}"; props) {
		if (item == SEPARATOR)
		{
			append_string_entry(props, "type", "separator");
		}
		else
		{
			append_string_entry(props, "label", item.label);
			append_string_entry(props, "icon-name", item.icon_name);
			append_bool_entry(props, "enabled", true);
			append_bool_entry(props, "visible", true);
			append_string_entry(props, "type", "standard");
		}
	};
}

fn void append_menu_root_properties(DBusMessageIter* iter)
{
	@with_container(iter, ARRAY, "{sv}"; props) {
		append_string_entry(props, "children-display", "submenu");
	};
}

fn void append_menu_layout(DBusMessageIter* iter)
{
	@with_container(iter, STRUCT, null; root) {
		append_int(root, MENU_ROOT_ID);
		append_menu_root_properties(root);
		@with_container(root, ARRAY, "v"; children) {
			foreach (item : MenuItem::values)
			{
				@with_container(children, VARIANT, "(ia{sv}av)"; variant) {
					@with_container(variant, STRUCT, null; child) {
						append_int(child, item.id());
						append_menu_item_properties(child, item);
						@with_container(child, ARRAY, "v"; grandchildren) {};
					};
				};
			}
		};
	};
}

fn void append_menu_group_properties(DBusMessageIter* iter)
{
	@with_container(iter, ARRAY, "(ia{sv})"; items) {
		@with_container(items, STRUCT, null; root) {
			append_int(root, MENU_ROOT_ID);
			append_menu_root_properties(root);
		};
		foreach (item : MenuItem::values)
		{
			@with_container(items, STRUCT, null; child) {
				append_int(child, item.id());
				append_menu_item_properties(child, item);
			};
		}
	};
}

const ZString INTROSPECT_ROOT =
	`<!DOCTYPE node PUBLIC "-//freedesktop//DTD D-BUS Object Introspection 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd">
<node>
  <node name="StatusNotifierItem"/>
  <node name="menu"/>
</node>
`;

const ZString INTROSPECT_SNI =
	`<!DOCTYPE node PUBLIC "-//freedesktop//DTD D-BUS Object Introspection 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd">
<node>
  <interface name="org.freedesktop.DBus.Introspectable">
    <method name="Introspect">
      <arg name="data" type="s" direction="out"/>
    </method>
  </interface>
  <interface name="org.freedesktop.DBus.Properties">
    <method name="Get">
      <arg name="interface" type="s" direction="in"/>
      <arg name="property" type="s" direction="in"/>
      <arg name="value" type="v" direction="out"/>
    </method>
    <method name="Set">
      <arg name="interface" type="s" direction="in"/>
      <arg name="property" type="s" direction="in"/>
      <arg name="value" type="v" direction="in"/>
    </method>
    <method name="GetAll">
      <arg name="interface" type="s" direction="in"/>
      <arg name="properties" type="a{sv}" direction="out"/>
    </method>
    <signal name="PropertiesChanged">
      <arg name="interface" type="s"/>
      <arg name="changed_properties" type="a{sv}"/>
      <arg name="invalidated_properties" type="as"/>
    </signal>
  </interface>
  <interface name="org.kde.StatusNotifierItem">
    <property name="Category" type="s" access="read"/>
    <property name="Id" type="s" access="read"/>
    <property name="Title" type="s" access="read"/>
    <property name="Status" type="s" access="read"/>
    <property name="WindowId" type="i" access="read"/>
    <property name="IconThemePath" type="s" access="read"/>
    <property name="ItemIsMenu" type="b" access="read"/>
    <property name="Menu" type="o" access="read"/>
    <property name="IconName" type="s" access="read"/>
    <property name="IconPixmap" type="a(iiay)" access="read"/>
    <property name="OverlayIconName" type="s" access="read"/>
    <property name="OverlayIconPixmap" type="a(iiay)" access="read"/>
    <property name="AttentionIconName" type="s" access="read"/>
    <property name="AttentionIconPixmap" type="a(iiay)" access="read"/>
    <property name="AttentionMovieName" type="s" access="read"/>
    <property name="ToolTip" type="(sa(iiay)ss)" access="read"/>
    <method name="ContextMenu">
      <arg name="x" type="i" direction="in"/>
      <arg name="y" type="i" direction="in"/>
    </method>
    <method name="Activate">
      <arg name="x" type="i" direction="in"/>
      <arg name="y" type="i" direction="in"/>
    </method>
    <method name="SecondaryActivate">
      <arg name="x" type="i" direction="in"/>
      <arg name="y" type="i" direction="in"/>
    </method>
    <method name="Scroll">
      <arg name="delta" type="i" direction="in"/>
      <arg name="orientation" type="s" direction="in"/>
    </method>
    <method name="ProvideXdgActivationToken">
      <arg name="token" type="s" direction="in"/>
    </method>
    <signal name="NewTitle"/>
    <signal name="NewIcon"/>
    <signal name="NewAttentionIcon"/>
    <signal name="NewOverlayIcon"/>
    <signal name="NewToolTip"/>
    <signal name="NewStatus">
      <arg name="status" type="s"/>
    </signal>
  </interface>
</node>
`;

const ZString INTROSPECT_MENU =
	`<!DOCTYPE node PUBLIC "-//freedesktop//DTD D-BUS Object Introspection 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd">
<node>
  <interface name="org.freedesktop.DBus.Introspectable">
    <method name="Introspect">
      <arg name="data" type="s" direction="out"/>
    </method>
  </interface>
  <interface name="com.canonical.dbusmenu">
    <property name="Version" type="u" access="read"/>
    <property name="TextDirection" type="s" access="read"/>
    <property name="Status" type="s" access="read"/>
    <property name="IconThemePath" type="as" access="read"/>
    <method name="GetLayout">
      <arg name="parentId" type="i" direction="in"/>
      <arg name="recursionDepth" type="i" direction="in"/>
      <arg name="propertyNames" type="as" direction="in"/>
      <arg name="revision" type="u" direction="out"/>
      <arg name="layout" type="(ia{sv}av)" direction="out"/>
    </method>
    <method name="GetGroupProperties">
      <arg name="ids" type="ai" direction="in"/>
      <arg name="propertyNames" type="as" direction="in"/>
      <arg name="properties" type="a(ia{sv})" direction="out"/>
    </method>
    <method name="GetProperty">
      <arg name="id" type="i" direction="in"/>
      <arg name="name" type="s" direction="in"/>
      <arg name="value" type="v" direction="out"/>
    </method>
    <method name="Event">
      <arg name="id" type="i" direction="in"/>
      <arg name="eventId" type="s" direction="in"/>
      <arg name="data" type="v" direction="in"/>
      <arg name="timestamp" type="u" direction="in"/>
    </method>
    <method name="EventGroup">
      <arg name="events" type="a(isvu)" direction="in"/>
      <arg name="idErrors" type="ai" direction="out"/>
    </method>
    <method name="AboutToShow">
      <arg name="id" type="i" direction="in"/>
      <arg name="needUpdate" type="b" direction="out"/>
    </method>
    <method name="AboutToShowGroup">
      <arg name="ids" type="ai" direction="in"/>
      <arg name="updatesNeeded" type="ai" direction="out"/>
      <arg name="idErrors" type="ai" direction="out"/>
    </method>
    <signal name="ItemsPropertiesUpdated">
      <arg name="updatedProps" type="a(ia{sv})" direction="out"/>
      <arg name="removedProps" type="a(ias)" direction="out"/>
    </signal>
    <signal name="LayoutUpdated">
      <arg name="revision" type="u" direction="out"/>
      <arg name="parent" type="i" direction="out"/>
    </signal>
    <signal name="ItemActivationRequested">
      <arg name="id" type="i" direction="out"/>
      <arg name="timestamp" type="u" direction="out"/>
    </signal>
  </interface>
</node>
`;

fn void handle_introspect(DBusConnection* conn, DBusMessage* msg)
{
	ZString xml = INTROSPECT_SNI;
	switch (dbus_message_get_path(msg).str_view())
	{
		case "/":     xml = INTROSPECT_ROOT;
		case "/menu": xml = INTROSPECT_MENU;
	}
	@reply(conn, msg; iter) { append_string(iter, xml); };
}

fn void handle_prop_get_all(DBusConnection* conn, DBusMessage* msg)
{
	ZString iface = "";
	DBusMessageIter args;
	if (dbus_message_iter_init(msg, &args)) dbus_message_iter_get_basic(&args, &iface);

	@reply(conn, msg; iter) {
		@with_container(iter, ARRAY, "{sv}"; dict) {
			if (iface == "org.kde.StatusNotifierItem")
			{
				foreach (name : ITEM_PROPERTIES)
				{
					@with_container(dict, DICT_ENTRY, null; entry) {
						append_string(entry, name);
						append_item_property(entry, name);
					};
				}
			}
		};
	};
}

<* Reads the second argument of `Properties.Get`. *>
fn ZString? requested_property(DBusMessage* msg)
{
	DBusMessageIter args;
	if (!dbus_message_iter_init(msg, &args) || !dbus_message_iter_next(&args)) return NOT_FOUND~;
	if (dbus_message_iter_get_arg_type(&args) != STRING) return NOT_FOUND~;
	ZString name;
	dbus_message_iter_get_basic(&args, &name);
	return name;
}

fn void handle_prop_get(DBusConnection* conn, DBusMessage* msg)
{
	DBusMessage* reply = dbus_message_new_method_return(msg);
	if (reply == null) return;
	defer dbus_message_unref(reply);

	DBusMessageIter iter;
	dbus_message_iter_init_append(reply, &iter);
	if (append_item_property(&iter, requested_property(msg) ?? ""))
	{
		dbus_connection_send(conn, reply, null);
	}
	else
	{
		send_error_reply(conn, msg, "org.freedesktop.DBus.Error.UnknownProperty", "Unknown property");
	}
}

fn void register_with_watcher(DBusConnection* conn)
{
	DBusMessage* msg = dbus_message_new_method_call(
		"org.kde.StatusNotifierWatcher",
		"/StatusNotifierWatcher",
		"org.kde.StatusNotifierWatcher",
		"RegisterStatusNotifierItem"
	);
	if (msg == null) return;
	defer dbus_message_unref(msg);

	DBusMessageIter iter;
	dbus_message_iter_init_append(msg, &iter);
	ZString service = "/StatusNotifierItem";
	dbus_message_iter_append_basic(&iter, STRING, &service);

	dbus_connection_send(conn, msg, null);
	dbus_connection_flush(conn);
}

fn void handle_menu_event(DBusMessageIter* event)
{
	int item_id;
	dbus_message_iter_get_basic(event, &item_id);
	if (!dbus_message_iter_next(event)) return;

	ZString event_id;
	dbus_message_iter_get_basic(event, &event_id);
	if (event_id != "clicked") return;

	foreach (item : MenuItem::values)
	{
		if (item.id() == item_id && item.action != NONE) tray::push_event(item.action);
	}
}

fn void handle_menu_properties(DBusConnection* conn, DBusMessage* msg, ZString member)
{
	const uint VERSION = 3;
	const ZString STATUS = "normal";

	switch (member.str_view())
	{
		case "GetAll":
			@reply(conn, msg; iter) {
				@with_container(iter, ARRAY, "{sv}"; props) {
					@with_dict_entry(props, "Version", "u"; variant) { append_uint(variant, VERSION); };
					append_string_entry(props, "Status", STATUS);
				};
			};
		case "Get":
			ZString name = requested_property(msg) ?? "";
			@reply(conn, msg; iter) {
				if (name == "Version")
				{
					@with_container(iter, VARIANT, "u"; variant) { append_uint(variant, VERSION); };
				}
				else if (name == "Status")
				{
					append_string_variant(iter, STATUS);
				}
			};
		case "Set":
			send_empty_reply(conn, msg);
	}
}

fn void handle_dbusmenu(DBusConnection* conn, DBusMessage* msg, ZString member)
{
	const uint LAYOUT_REVISION = 1;

	if (dbus_message_get_interface(msg) == "org.freedesktop.DBus.Properties")
	{
		handle_menu_properties(conn, msg, member);
		return;
	}

	DBusMessageIter args;
	switch (member.str_view())
	{
		case "GetLayout":
			@reply(conn, msg; iter) {
				append_uint(iter, LAYOUT_REVISION);
				append_menu_layout(iter);
			};
		case "GetGroupProperties":
			@reply(conn, msg; iter) { append_menu_group_properties(iter); };
		case "AboutToShow":
			@reply(conn, msg; iter) { append_bool(iter, false); };
		case "AboutToShowGroup":
			@reply(conn, msg; iter) {
				@with_container(iter, ARRAY, "i"; updates) {};
				@with_container(iter, ARRAY, "i"; errors) {};
			};
		case "Event":
			if (dbus_message_iter_init(msg, &args)) handle_menu_event(&args);
		case "EventGroup":
			if (dbus_message_iter_init(msg, &args) && dbus_message_iter_get_arg_type(&args) == ARRAY)
			{
				DBusMessageIter events;
				dbus_message_iter_recurse(&args, &events);
				while (dbus_message_iter_get_arg_type(&events) == STRUCT)
				{
					DBusMessageIter event;
					dbus_message_iter_recurse(&events, &event);
					handle_menu_event(&event);
					dbus_message_iter_next(&events);
				}
			}
			@reply(conn, msg; iter) {
				@with_container(iter, ARRAY, "i"; errors) {};
			};
		default:
			send_empty_reply(conn, msg);
	}
}

fn void handle_message(DBusConnection* conn, DBusMessage* msg)
{
	int msg_type = dbus_message_get_type(msg);
	if (msg_type == DBUS_MESSAGE_TYPE_SIGNAL)
	{
		ZString member = dbus_message_get_member(msg);
		if (member == "StatusNotifierWatcherRegistered")
		{
			register_with_watcher(conn);
		}
		return;
	}

	if (msg_type != DBUS_MESSAGE_TYPE_METHOD_CALL) return;

	ZString member = dbus_message_get_member(msg);
	if (member == null) return;

	if (member == "Introspect")
	{
		handle_introspect(conn, msg);
		return;
	}

	if (dbus_message_get_path(msg) == "/menu")
	{
		handle_dbusmenu(conn, msg, member);
		return;
	}

	ZString iface = dbus_message_get_interface(msg);
	if (iface == "org.freedesktop.DBus.Properties")
	{
		switch (member.str_view())
		{
			case "Get":
				handle_prop_get(conn, msg);
			case "GetAll":
				handle_prop_get_all(conn, msg);
			case "Set":
				send_empty_reply(conn, msg);
		}
		return;
	}

	if (iface == "org.kde.StatusNotifierItem")
	{
		switch (member.str_view())
		{
			case "Activate":
				tray::push_event(TOGGLE_WINDOW);
			case "SecondaryActivate":
				tray::push_event(TOGGLE_PLAYBACK);
			case "Scroll":
				DBusMessageIter iter;
				if (dbus_message_iter_init(msg, &iter) && dbus_message_iter_get_arg_type(&iter) == INT32)
				{
					int delta = 0;
					dbus_message_iter_get_basic(&iter, &delta);
					tray::push_event(VOLUME_CHANGE, delta > 0 ? -1 : 1);
				}
		}
		send_empty_reply(conn, msg);
		return;
	}
}

fn int worker(void* arg @unused)
{
	while (state.running)
	{
		dbus_connection_read_write(state.conn, 50);

		DBusMessage* msg;
		while ((msg = dbus_connection_pop_message(state.conn)) != null)
		{
			handle_message(state.conn, msg);
			dbus_message_unref(msg);
		}

		if (tray::take_tooltip_changed())
		{
			if (DBusMessage* signal = dbus_message_new_signal("/StatusNotifierItem", "org.kde.StatusNotifierItem", "NewToolTip"))
			{
				dbus_connection_send(state.conn, signal, null);
				dbus_message_unref(signal);
			}
		}

		dbus_connection_flush(state.conn);
	}
	return 0;
}

fn bool init(char[] rgba_pixels, int w, int h)
{
	dbus_threads_init_default();

	DBusError err;
	dbus_error_init(&err);
	defer dbus_error_free(&err);

	DBusConnection* conn = dbus_bus_get_private(DBUS_BUS_SESSION, &err);
	if (conn == null) return false;

	state.icon_w = w;
	state.icon_h = h;
	sz pixel_count = rgba_pixels.len / 4;
	state.icon_argb = mem::new_array(char, pixel_count * 4);

	for (sz i = 0; i < pixel_count; i++)
	{
		sz p = i * 4;
		state.icon_argb[p + 0] = rgba_pixels[p + 3];
		state.icon_argb[p + 1] = rgba_pixels[p + 0];
		state.icon_argb[p + 2] = rgba_pixels[p + 1];
		state.icon_argb[p + 3] = rgba_pixels[p + 2];
	}

	ZString bus_name = string::tformat_zstr("org.kde.StatusNotifierItem-%d-1", posix::getpid());
	dbus_bus_request_name(conn, bus_name, DBUS_NAME_FLAG_DO_NOT_QUEUE, &err);

	dbus_bus_add_match(conn, "type='signal',interface='org.kde.StatusNotifierWatcher',member='StatusNotifierWatcherRegistered'", &err);
	register_with_watcher(conn);

	state.conn = conn;
	state.running = true;
	if (catch state.thread.create(&worker, null))
	{
		disconnect();
		return false;
	}
	return true;
}

fn void destroy()
{
	state.running = false;
	state.thread.join();
	disconnect();
}

fn void disconnect() @local
{
	dbus_connection_close(state.conn);
	dbus_connection_unref(state.conn);
	mem::free(state.icon_argb);
	state = {};
}
