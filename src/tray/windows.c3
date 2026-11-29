module tray::windows @feat(WIN32);
import std;

struct NotifyIconDataW
{
	uint cb_size;
	Win32_HWND hwnd;
	uint u_id;
	uint u_flags;
	uint u_callback_message;
	Win32_HICON h_icon;
	Char16[128] sz_tip;
	uint dw_state;
	uint dw_state_mask;
	Char16[256] sz_info;
	uint u_version;
	Char16[64] sz_info_title;
	uint dw_info_flags;
	char[16] guid_item;
	Win32_HICON h_balloon_icon;
}

struct BitmapInfoHeader
{
	uint bi_size;
	int bi_width;
	int bi_height;
	ushort bi_planes;
	ushort bi_bit_count;
	uint bi_compression;
	uint bi_size_image;
	int bi_x_pels_per_meter;
	int bi_y_pels_per_meter;
	uint bi_clr_used;
	uint bi_clr_important;
}

const uint NIM_ADD        = 0x00000000;
const uint NIM_MODIFY     = 0x00000001;
const uint NIM_DELETE     = 0x00000002;
const uint NIM_SETVERSION = 0x00000004;

const uint NOTIFYICON_VERSION_4 = 4;

const uint NIF_MESSAGE = 0x00000001;
const uint NIF_ICON    = 0x00000002;
const uint NIF_TIP     = 0x00000004;

const uint WM_USER         = 0x0400;
const uint WM_TRAYICON     = WM_USER + 1;
const uint WM_TRAY_UPDATE  = WM_USER + 2;
const uint WM_NULL         = 0x0000;
const uint WM_CONTEXTMENU  = 0x007B;
const uint NIN_SELECT      = WM_USER + 0;

const uint MF_STRING       = 0x00000000;
const uint MF_SEPARATOR    = 0x00000800;
const uint TPM_RETURNCMD   = 0x0100;
const uint TPM_RIGHTBUTTON = 0x0002;

extern fn Win32_HMENU create_popup_menu() @cname("CreatePopupMenu");
extern fn Win32_BOOL append_menu_w(Win32_HMENU menu, uint flags, uptr new_item_id, WString new_item) @cname("AppendMenuW");
extern fn Win32_BOOL track_popup_menu(Win32_HMENU menu, uint flags, int x, int y, int reserved, Win32_HWND hwnd, Win32_RECT* rect) @cname("TrackPopupMenu");
extern fn Win32_BOOL destroy_menu(Win32_HMENU menu) @cname("DestroyMenu");

extern fn Win32_BOOL shell_notify_icon_w(uint message, NotifyIconDataW* data) @cname("Shell_NotifyIconW") @link("shell32");

struct State
{
	Win32_HWND hwnd;
	Win32_HICON hicon;
	Thread thread;
	bool running;
	bool ready;
}

State state;

fn Win32_HICON create_hicon(char[] rgba, int w, int h)
{
	BitmapInfoHeader bi = {
		.bi_size = BitmapInfoHeader::size,
		.bi_width = w,
		.bi_height = -h,
		.bi_planes = 1,
		.bi_bit_count = 32,
		.bi_compression = win32::BI_RGB
	};

	void* bits = null;
	Win32_HDC hdc = win32::getDC(null);
	Win32_HBITMAP hbm_color = win32::createDIBSection(hdc, &bi, win32::DIB_RGB_COLORS, &bits, null, 0);
	win32::releaseDC(null, hdc);

	if (hbm_color == null || bits == null) return null;

	char* dst = bits;
	sz count = rgba.len / 4;
	for (sz i = 0; i < count; i++)
	{
		sz p = i * 4;
		dst[p + 0] = rgba[p + 2];
		dst[p + 1] = rgba[p + 1];
		dst[p + 2] = rgba[p + 0];
		dst[p + 3] = rgba[p + 3];
	}

	Win32_HBITMAP hbm_mask = win32::createBitmap(w, h, 1, 1, null);
	Win32_ICONINFO ii = {
		.fIcon = 1,
		.hbmMask = hbm_mask,
		.hbmColor = hbm_color
	};

	Win32_HICON hicon = win32::createIconIndirect(&ii);
	win32::deleteObject(hbm_color);
	win32::deleteObject(hbm_mask);
	return hicon;
}

fn void NotifyIconDataW.set_tip(&self) => @pool()
{
	if (try tip = tray::tooltip_text().to_temp_utf16())
	{
		sz len = math::min(tip.len, self.sz_tip.len - 1);
		self.sz_tip[:len] = tip[:len];
		self.sz_tip[len] = 0;
	}
}

fn void apply_tooltip()
{
	NotifyIconDataW nid = {
		.cb_size = NotifyIconDataW::size,
		.hwnd = state.hwnd,
		.u_id = 1,
		.u_flags = NIF_TIP
	};
	nid.set_tip();
	shell_notify_icon_w(NIM_MODIFY, &nid);
}

fn void show_menu(Win32_HWND hwnd)
{
	Win32_POINT pt;
	win32::getCursorPos(&pt);

	Win32_HMENU hmenu = create_popup_menu();
	append_menu_w(hmenu, MF_STRING, TrayAction.TOGGLE_WINDOW.ordinal, @wstring("Show / Hide"));
	append_menu_w(hmenu, MF_STRING, TrayAction.TOGGLE_PLAYBACK.ordinal, @wstring("Play / Pause"));
	append_menu_w(hmenu, MF_STRING, TrayAction.PREV_TRACK.ordinal, @wstring("Previous"));
	append_menu_w(hmenu, MF_STRING, TrayAction.NEXT_TRACK.ordinal, @wstring("Next"));
	append_menu_w(hmenu, MF_SEPARATOR, 0, null);
	append_menu_w(hmenu, MF_STRING, TrayAction.QUIT.ordinal, @wstring("Quit"));

	win32::setForegroundWindow(hwnd);
	int cmd = track_popup_menu(hmenu, TPM_RETURNCMD | TPM_RIGHTBUTTON, pt.x, pt.y, 0, hwnd, null);
	win32::postMessageW(hwnd, WM_NULL, 0, 0);
	destroy_menu(hmenu);

	if (cmd > 0) tray::push_event(TrayAction::from_ordinal(cmd));
}

fn Win32_LRESULT wnd_proc(Win32_HWND hwnd, Win32_UINT msg, Win32_WPARAM wparam, Win32_LPARAM lparam)
{
	switch (msg)
	{
		case WM_TRAY_UPDATE:
			apply_tooltip();
			return 0;

		case WM_TRAYICON:
			uint event = (uint)(lparam & 0xFFFF);
			switch (event)
			{
				case NIN_SELECT:
					tray::push_event(TOGGLE_WINDOW);
					return 0;

				case win32::WM_MBUTTONUP:
					tray::push_event(TOGGLE_PLAYBACK);
					return 0;

				case WM_CONTEXTMENU:
					show_menu(hwnd);
					return 0;

				case win32::WM_MOUSEWHEEL:
					short delta = (short)(wparam >> 16);
					tray::push_event(VOLUME_CHANGE, delta > 0 ? 1 : -1);
					return 0;
			}
			return 0;

		case win32::WM_CLOSE:
			NotifyIconDataW nid = {
				.cb_size = NotifyIconDataW::size,
				.hwnd = hwnd,
				.u_id = 1
			};
			shell_notify_icon_w(NIM_DELETE, &nid);

			if (state.hicon != null)
			{
				win32::destroyIcon(state.hicon);
				state.hicon = null;
			}
			win32::destroyWindow(hwnd);
			win32::postQuitMessage(0);
			return 0;
	}
	return win32::defWindowProcW(hwnd, msg, wparam, lparam);
}

fn int worker(void* arg @unused) => @pool_init(mem, 32 * 1024)
{
	Win32_WNDCLASSEXW wc = {
		.cbSize = Win32_WNDCLASSEXW::size,
		.lpfnWndProc = &wnd_proc,
		.hInstance = win32::getModuleHandleW(null),
		.lpszClassName = @wstring("c3aud_tray_class")
	};
	win32::registerClassExW(&wc);

	Win32_HWND hwnd = win32::createWindowExW(
		0,
		@wstring("c3aud_tray_class"),
		@wstring("c3aud_tray"),
		0,
		0, 0, 0, 0,
		null, null,
		wc.hInstance,
		null
	);

	if (hwnd == null)
	{
		state.running = false;
		return 1;
	}

	state.hwnd = hwnd;

	NotifyIconDataW nid = {
		.cb_size = NotifyIconDataW::size,
		.hwnd = hwnd,
		.u_id = 1,
		.u_flags = NIF_MESSAGE | NIF_ICON | NIF_TIP,
		.u_callback_message = WM_TRAYICON,
		.h_icon = state.hicon
	};

	nid.set_tip();

	shell_notify_icon_w(NIM_ADD, &nid);

	nid.u_version = NOTIFYICON_VERSION_4;
	shell_notify_icon_w(NIM_SETVERSION, &nid);

	state.ready = true;

	Win32_MSG msg;
	while (win32::getMessageW(&msg, null, 0, 0) > 0)
	{
		win32::translateMessage(&msg);
		win32::dispatchMessage(&msg);
	}
	return 0;
}

fn bool init(char[] rgba_pixels, int w, int h)
{
	state.hicon = create_hicon(rgba_pixels, w, h);
	if (state.hicon == null) return false;

	state.running = true;
	if (catch state.thread.create(&worker, null))
	{
		state.running = false;
		win32::destroyIcon(state.hicon);
		state.hicon = null;
		return false;
	}

	while (!state.ready && state.running)
	{
		thread::sleep_ms(1);
	}
	return state.ready;
}

fn void request_tooltip_update()
{
	win32::postMessageW(state.hwnd, WM_TRAY_UPDATE, 0, 0);
}

fn void destroy()
{
	state.running = false;
	win32::postMessageW(state.hwnd, win32::WM_CLOSE, 0, 0);
	state.thread.join();
	state.ready = false;
}
