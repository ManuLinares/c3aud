module tray::mac @feat(MACOS, DARWIN);
import std;

alias SendInitBitmap = fn ObjId(ObjId self, ObjSel op, void* planes, long w, long h, long bps, long spp, bool has_alpha, bool is_planar, ObjId color_space, ulong bitmap_format, long bytes_per_row, long bits_per_pixel);

struct State
{
	ObjId status_item;
	ObjId target;
}

State state;

fn ObjId ns_string(String s) => @pool()
{
	return objc::@class("NSString").send(ObjId, "stringWithUTF8String:", s.zstr_tcopy());
}

fn void on_menu_item(ObjId self @unused, ObjSel op @unused, ObjId sender)
{
	tray::push_event(TrayAction::from_ordinal(sender.send(long, "tag")));
}

fn void add_menu_item(ObjId menu, String title, TrayAction action)
{
	ObjId item = objc::@class("NSMenuItem").alloc().send(ObjId, "initWithTitle:action:keyEquivalent:",
		ns_string(title), objc::sel_registerName("onMenuItem:"), ns_string(""));
	item.send_void("setTarget:", state.target);
	item.send_void("setTag:", (long)action.ordinal);
	menu.send_void("addItem:", item);
}

fn ObjId status_view() => state.status_item.send(ObjId, "button") ?: state.status_item;

fn void apply_tooltip() => @pool()
{
	status_view().send_void("setToolTip:", ns_string(tray::tooltip_text()));
}

fn bool init(char[] rgba_pixels, int w, int h) => @pool()
{
	ObjId status_bar = objc::@class("NSStatusBar").send(ObjId, "systemStatusBar");
	if (!status_bar) return false;

	state.status_item = status_bar.send(ObjId, "statusItemWithLength:", -1.0);
	if (!state.status_item) return false;
	state.status_item.retain();

	ObjId rep = objc::msg_send(objc::@class("NSBitmapImageRep").alloc(), SendInitBitmap,
		"initWithBitmapDataPlanes:pixelsWide:pixelsHigh:bitsPerSample:samplesPerPixel:hasAlpha:isPlanar:colorSpaceName:bitmapFormat:bytesPerRow:bitsPerPixel:",
		null,
		w,
		h,
		8,
		4,
		true,
		false,
		ns_string("NSCalibratedRGBColorSpace"),
		2,
		(long)w * 4,
		32
	);

	char* pixels = rep.send(char*, "bitmapData");
	if (pixels != null) mem::copy(pixels, rgba_pixels.ptr, rgba_pixels.len);

	ObjId img = objc::@class("NSImage").alloc().send(ObjId, "init");
	img.send_void("addRepresentation:", rep);
	img.send_void("setSize:", (CGSize){ 18.0, 18.0 });
	img.send_void("setTemplate:", false);
	status_view().send_void("setImage:", img);

	ObjClass target_class = objc::@class("NSObject").new_subclass("C3AudTrayTarget");
	if (target_class)
	{
		target_class.add_method("onMenuItem:", &on_menu_item, "v@:@");
		objc::registerClassPair(target_class);
	}
	else
	{
		target_class = objc::getClass("C3AudTrayTarget");
	}
	state.target = target_class.alloc().send(ObjId, "init");

	ObjId menu = objc::@class("NSMenu").alloc().send(ObjId, "init");
	add_menu_item(menu, "Show / Hide", TOGGLE_WINDOW);
	add_menu_item(menu, "Play / Pause", TOGGLE_PLAYBACK);
	add_menu_item(menu, "Previous Track", PREV_TRACK);
	add_menu_item(menu, "Next Track", NEXT_TRACK);
	menu.send_void("addItem:", objc::@class("NSMenuItem").send(ObjId, "separatorItem"));
	add_menu_item(menu, "Quit", QUIT);
	state.status_item.send_void("setMenu:", menu);

	apply_tooltip();
	return true;
}

fn void destroy()
{
	ObjId bar = objc::@class("NSStatusBar").send(ObjId, "systemStatusBar");
	bar.send_void("removeStatusItem:", state.status_item);
	state.status_item.release();
	state.target.release();
	state = {};
}
