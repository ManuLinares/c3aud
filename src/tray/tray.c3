module tray;
import std;

const String APP_NAME = "c3aud";

enum TrayAction
{
	NONE,
	TOGGLE_WINDOW,
	TOGGLE_PLAYBACK,
	PREV_TRACK,
	NEXT_TRACK,
	QUIT,
	VOLUME_CHANGE
}

struct TrayEvent
{
	TrayAction action;
	int scroll_delta;
}

struct SharedState
{
	Mutex lock;
	bool initialized;
	FixedList{TrayEvent, 16} events;
	ZString title;
	ZString desc;
	bool tooltip_changed;
}

SharedState shared;

fn void init(char[] rgba_pixels, int w, int h)
{
	if (shared.initialized) return;
	if (catch shared.lock.init()) return;
	set_tooltip(APP_NAME, "");
	shared.tooltip_changed = false;

	$switch:
		$case $feat(LINUX):
			shared.initialized = tray::linux::init(rgba_pixels, w, h);
		$case $feat(WIN32):
			shared.initialized = tray::windows::init(rgba_pixels, w, h);
		$case $feat(MACOS) ||| $feat(DARWIN):
			shared.initialized = tray::mac::init(rgba_pixels, w, h);
		$default:
	$endswitch
}

fn void update_tooltip(String title, String desc)
{
	if (!shared.initialized) return;
	set_tooltip(title, desc);

	$switch:
		$case $feat(WIN32):
			tray::windows::request_tooltip_update();
		$case $feat(MACOS) ||| $feat(DARWIN):
			gfx::wake();
		$default:
	$endswitch
}

fn bool poll_event(TrayEvent* out)
{
	if (!shared.initialized) return false;

	$if $feat(MACOS) ||| $feat(DARWIN):
		if (take_tooltip_changed()) tray::mac::apply_tooltip();
	$endif

	shared.lock.lock();
	defer shared.lock.unlock();
	if (try event = shared.events.pop_first())
	{
		*out = event;
		return true;
	}
	return false;
}

fn void destroy()
{
	if (!shared.initialized) return;

	$switch:
		$case $feat(LINUX):
			tray::linux::destroy();
		$case $feat(WIN32):
			tray::windows::destroy();
		$case $feat(MACOS) ||| $feat(DARWIN):
			tray::mac::destroy();
		$default:
	$endswitch

	free_tooltip();
	shared.lock.destroy();
	shared.initialized = false;
}

fn void push_event(TrayAction action, int scroll = 0)
{
	shared.lock.@in_lock()
	{
		if (!shared.events.is_full()) shared.events.push({ action, scroll });
	};
	gfx::wake();
}

fn void free_tooltip()
{
	mem::free(shared.title);
	mem::free(shared.desc);
}

fn void set_tooltip(String title, String desc)
{
	shared.lock.lock();
	defer shared.lock.unlock();
	free_tooltip();
	shared.title = title.zstr_copy(mem);
	shared.desc = desc.zstr_copy(mem);
	shared.tooltip_changed = true;
}

fn bool take_tooltip_changed()
{
	shared.lock.lock();
	defer shared.lock.unlock();
	defer shared.tooltip_changed = false;
	return shared.tooltip_changed;
}

// Temp allocated.
fn String tooltip_text()
{
	shared.lock.lock();
	defer shared.lock.unlock();
	if (!shared.desc[0]) return shared.title.tcopy();
	return string::tformat("%s - %s", shared.title, shared.desc);
}
