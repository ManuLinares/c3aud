module c3aud;
import std, miniaudio::ma, avutil, tray;

const String WINDOW_TITLE    = "C3 Audio Station";
const int WINDOW_WIDTH       = 760;
const int WINDOW_HEIGHT      = 600;
const int WINDOW_MIN_WIDTH   = 480;
const int WINDOW_MIN_HEIGHT  = 320;

const float SEEK_STEP_SEC            = 5.0f;
const float VOLUME_STEP              = 0.05f;
const float SCROLL_WHEEL_ROWS        = 3.0f;
const double DOUBLE_CLICK_TIMEOUT_SEC = 0.35;

faultdef AUDIO_DEVICE_FAILED;

AppState state;
struct AppState
{
	GfxWindow* win;
	AudioEngine audio;
	MaDevice* device;

	Playlist playlist;
	int scroll_row;
	String soundfont_cli_path;

	// UI Interaction State
	double last_click_time;
	int last_clicked_idx;
	int drag_source_idx;
	UiControl drag;
	bool drag_active;
	GfxPoint drag_start_pos;
	int drag_target_idx;
	int scrollbar_drag_offset;
	int last_seek_mouse_x;
	GfxMouseIcon cursor_icon;
	int drop_insert_idx;

	Renderer renderer;
}

alias EmCallback @feat(EMSCRIPTEN | WASM) = fn void();
extern fn void emscripten_set_main_loop(
	EmCallback func,
	int fps,
	int simulate_infinite_loop
) @cname("emscripten_set_main_loop") @feat(EMSCRIPTEN | WASM);

alias EmTimerCallback @feat(EMSCRIPTEN | WASM) = fn void(void*);
extern fn int emscripten_set_interval(
	EmTimerCallback func,
	double interval_ms,
	void* user_data
) @cname("emscripten_set_interval") @feat(EMSCRIPTEN | WASM);

fn void on_repaint(GfxWindow* w, GfxRect rect @unused) => @pool()
{
	// Modal resizes block the main loop but still repaint.
	handle_track_end();

	GfxSize win_sz = w.fetch_size();
	GfxSize px_sz  = w.get_size_in_pixels();
	gl_viewport(0, 0, px_sz.x, px_sz.y);

	gl_clear_color(...Color.BACKGROUND.rgba);
	gl_color_mask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
	gl_clear(GL_COLOR_BUFFER_BIT);
	gl_color_mask(GL_TRUE, GL_TRUE, GL_TRUE, GL_FALSE);

	UiLayout layout = compute_layout(win_sz);
	draw_oscilloscope(&layout);
	GfxPoint mouse = w.get_mouse();
	UiControl hovered = control_at(mouse, &layout);
	draw_ui(mouse, hovered, &layout);
	update_cursor(hovered);

	w.swap_opengl_buffers();
}

fn bool is_shift_down() => gfx::is_key_down(SHIFT_L) || gfx::is_key_down(SHIFT_R);

fn void change_volume(float steps)
{
	state.audio.volume = math::clamp(state.audio.volume + steps * VOLUME_STEP, 0.0f, 1.0f);
}

fn void dispatch_pending_events()
{
	while (try event = gfx::poll()) dispatch_event(&event);
}

fn void dispatch_event(GfxEvent* e)
{
	UiLayout layout = compute_layout(state.win.get_size());

	switch (e.type)
	{
		case WINDOW_RESIZED:
		case SCALE_UPDATED:
			GfxSize px_sz = state.win.get_size_in_pixels();
			gl_viewport(0, 0, px_sz.x, px_sz.y);

		case KEY_PRESSED:
			handle_key(e, &layout);

		case KEY_CHAR:
			uint cp = e.key_char.value;
			if ((cp > ' ' && cp <= '~') || (cp >= 160 && cp <= 255) || (cp == ' ' && state.playlist.filter_active))
			{
				filter_append(cp);
			}

		case MOUSE_SCROLL:
			float dir = math::copysign(1.0f, e.delta.vector.y);
			GfxPoint m = state.win.get_mouse();

			switch (control_at(m, &layout))
			{
				case VOLUME:
					change_volume(dir);
				case TIMELINE:
					state.audio.seek_relative(dir * SEEK_STEP_SEC);
				default:
					int max_s = layout.max_scroll(state.playlist.view_count());
					state.scroll_row = math::clamp(state.scroll_row - (int)(dir * SCROLL_WHEEL_ROWS), 0, max_s);
			}

		case MOUSE_MOTION:
			handle_drag(e.mouse.pos, &layout);

		case DATA_DRAG:
			if (e.drag.action == EXIT || e.drag.data_type != FILE)
			{
				state.drop_insert_idx = -1;
			}
			else
			{
				state.drop_insert_idx = drop_target_index(e.drag.pos, &layout);
			}

		case DATA_DROP:
			handle_drop(e, &layout);

		case MOUSE_BUTTON_PRESSED:
			handle_mouse_click(state.win.get_mouse(), e.button.value, &layout);

		case MOUSE_BUTTON_RELEASED:
			if (e.button.value == LEFT)
			{
				handle_mouse_release();
			}

		default:
			break;
	}
}

fn void handle_key(GfxEvent* e, UiLayout* layout)
{
	log::debug("key pressed: val=%d rep=%s", e.key.value, e.key.repeat, category: log::CATEGORY_INPUT);

	switch (e.key.value)
	{
		case ESCAPE:
			if (state.playlist.filter_active)
			{
				filter_deactivate();
			}
		case BACK_SPACE:
			filter_backspace();
		case SPACE:
			if (!state.playlist.filter_active && !e.key.repeat)
			{
				toggle_playback();
			}
		case ENTER:
			play_selected_or_first();
		case UP:
			move_selection(-1);
		case DOWN:
			move_selection(1);
		case PAGE_UP:
			move_selection(-layout.visible_rows);
		case PAGE_DOWN:
			move_selection(layout.visible_rows);
		case HOME:
			move_selection(-state.playlist.count());
		case END:
			move_selection(state.playlist.count());
		case LEFT:
			state.audio.seek_relative(-SEEK_STEP_SEC);
		case RIGHT:
			state.audio.seek_relative(SEEK_STEP_SEC);
		case DELETE:
			remove_selected_tracks();
		case F11:
			state.win.set_fullscreen(!state.win.is_fullscreen());
		default:
			break;
	}
}

fn void handle_drop(GfxEvent* e, UiLayout* layout)
{
	if (state.drop_insert_idx < 0)
	{
		state.drop_insert_idx = drop_target_index(state.win.get_mouse(), layout);
	}

	if (state.playlist.filter_active)
	{
		filter_deactivate();
	}

	for (GfxDataDropNode* node = e.drop.value; node != null; node = node.next)
	{
		if (node.type == FILE) state.playlist.add_path((String)node.data, &state.drop_insert_idx);
	}
	state.drop_insert_idx = -1;
}

fn void main(String[] args) @winmain
{
	List{String} cli_paths;
	cli_paths.init(mem);
	defer {
		foreach (path : cli_paths) mem::free(path);
		cli_paths.free();
	}

	if (!parse_cli_args(args, &cli_paths)) return;

	if (catch err = init_app())
	{
		io::eprintfn("Startup failed: %s", err);
		os::exit(1);
	}

	int insert_idx = 0;
	foreach (path : cli_paths)
	{
		state.playlist.add_path(path, &insert_idx);
	}
	if (state.playlist.count() > 0)
	{
		state.playlist.selected_idx = 0;
		state.playlist.anchor_idx = 0;
	}

	$if $feat(EMSCRIPTEN | WASM):
		// Hidden tabs stop the main loop but not timers.
		const double AUDIO_PUMP_INTERVAL_MS = 500;
		emscripten_set_interval(&pump_audio, AUDIO_PUMP_INTERVAL_MS, null);
		emscripten_set_main_loop(&step_web, 0, 1);
	$else
		on_repaint(state.win, state.win.bounds);

		while (!state.win.should_close()) run_frame();
		cleanup_app();
	$endif
}

<* @return "True if there were any events" *>
fn bool handle_tray_events()
{
	bool handled = false;
	TrayEvent tev;
	while (tray::poll_event(&tev))
	{
		handled = true;
		switch (tev.action)
		{
			case TOGGLE_WINDOW:
				state.win.is_hidden() ? state.win.show() : state.win.hide();
			case TOGGLE_PLAYBACK:
				toggle_playback();
			case PREV_TRACK:
				play_prev_track();
			case NEXT_TRACK:
				play_next_track();
			case QUIT:
				state.win.set_should_close(true);
			case VOLUME_CHANGE:
				change_volume(tev.scroll_delta);
			default:
				break;
		}
	}
	return handled;
}

fn void run_frame() @feat(!EMSCRIPTEN & !WASM) => @pool()
{
	const Duration FRAME_DURATION    = time::SEC / 60;
	const Duration BG_PROBE_BUDGET   = time::MS * 50;
	const Duration BG_PROBE_INTERVAL = time::MS * 20;

	bool needs_repaint = handle_tray_events();
	handle_track_end();

	bool visible = !state.win.is_minimized() && !state.win.is_hidden() && state.win.width > 0 && state.win.height > 0;
	bool needs_background_work = state.playlist.unprobed_count > 0;

	if (needs_repaint && visible) on_repaint(state.win, state.win.bounds);

	switch
	{
		case visible && (state.audio.is_playing || state.drag == PLAYLIST || needs_background_work):
			Time deadline = time::now() + FRAME_DURATION;

			dispatch_pending_events();

			on_repaint(state.win, state.win.bounds);

			if (time::now() < deadline)
			{
				probe_tracks(deadline);
				if (needs_background_work && state.playlist.unprobed_count == 0) on_repaint(state.win, state.win.bounds);
			}

			Duration remaining = deadline - time::now();
			if (remaining > time::DURATION_ZERO)
			{
				if (try ev = gfx::wait(remaining))
				{
					dispatch_event(&ev);
				}
			}
		case needs_background_work:
			Time deadline = time::now() + BG_PROBE_BUDGET;

			dispatch_pending_events();

			probe_tracks(deadline);

			if (try ev = gfx::wait(BG_PROBE_INTERVAL))
			{
				dispatch_event(&ev);
			}
		default:
			if (try ev = gfx::wait(gfx::WAIT_FOREVER))
			{
				dispatch_event(&ev);
				dispatch_pending_events();
				if (!state.win.is_minimized() && !state.win.is_hidden())
				{
					on_repaint(state.win, state.win.bounds);
				}
			}
	}
}

fn void pump_audio(void* user_data @unused) => @pool()
{
	handle_track_end();
	while (state.audio.stream_chunk());
}

fn void step_web() => @pool()
{
	while (try ev = gfx::poll(state.win))
	{
		dispatch_event(&ev);
	}
	pump_audio(null);
	probe_tracks(time::now() + time::MS * 8);
	UiLayout layout = compute_layout(state.win.get_size());
	handle_drag(state.win.get_mouse(), &layout);
	on_repaint(state.win, state.win.bounds);
}

fn GfxRect get_active_workarea()
{
	GfxPoint mouse = gfx::get_global_mouse();
	foreach (mon : gfx::get_monitors())
	{
		GfxRect wa = mon.get_workarea();
		if (wa.contains_point(mouse)) return wa;
	}
	if (try prim = gfx::get_primary_monitor())
	{
		$if $feat(EMSCRIPTEN | WASM):
			GfxSize size = prim.get_mode().size;
			return { 0, 0, size.x, size.y };
		$else
			return prim.get_workarea();
		$endif
	}
	return { 0, 0, WINDOW_WIDTH, WINDOW_HEIGHT };
}

fn bool parse_cli_args(String[] args, List{String}* cli_paths) => @pool()
{
	bool help = false;
	int verbosity = 0;
	String soundfont = "";

	sz? res = argparse::@parse(args,
		"h*", "help*",      "Show this help screen",                 &help,
		"v+", "verbose+",   "Increase verbosity (-v, -vv, -vvv)",    &verbosity,
		"s",  "soundfont",  "Custom SoundFont (.sf2) path",          &soundfont
	);

	if (catch err = res)
	{
		if (err == argparse::HELP_REQUESTED) return false;
		String prog_name = args.len > 0 ? (args[0].file_tbasename() ?? args[0]) : "c3aud";
		io::eprintfn("Option error: %s (near '%s')", err, argparse::last_opt);
		io::eprintfn("Try '%s -h' or '--help' for more information.", prog_name);
		os::exit(1);
	}

	switch (verbosity)
	{
		case 1:
			log::set_priority_all(INFO);
			avutil::av_log_set_level(WARNING);
		case 2:
			log::set_priority_all(DEBUG);
			avutil::av_log_set_level(INFO);
		case 3..int::max:
			log::set_priority_all(VERBOSE);
			avutil::av_log_set_level(VERBOSE);
		default:
			log::set_priority_all(ERROR);
			avutil::av_log_set_level(ERROR);
	}

	if (soundfont)
	{
		state.soundfont_cli_path = soundfont.copy(mem);
	}

	foreach (path : args[res..]) cli_paths.push(path.copy(mem));
	return true;
}

fn void? init_app()
{
	avutil::av_log_set_callback(&custom_av_log_callback);

	state.audio = {
		.volume = 1.0f,
		.disk_thread_running = true,
		.requested_seek = -1
	};
	state.audio.stream_lock.init()!;
	state.audio.buffer_needed.init()!;

	state.playlist.init();
	state.drop_insert_idx = -1;

	GfxInitOption opts = { .init_opengl, .enable_x11_resize_sync };
	gfx::init(WINDOW_TITLE, opts)!;

	GfxRect wa = get_active_workarea();

	GfxWindowFlags wflags = { .focus, .open_gl, .allow_dnd, .transparent };
	$if $feat(EMSCRIPTEN | WASM):
		wflags.maximize = true;
	$endif
	state.win = gfx::create_window(WINDOW_TITLE, wa.x, wa.y, WINDOW_WIDTH, wa.height, wflags)!;
	state.win.set_min_size({ WINDOW_MIN_WIDTH, WINDOW_MIN_HEIGHT });
	// Vsync blocks while the window is occluded.
	state.win.set_opengl_swap_interval(0);
	state.win.set_repaint_callback(&on_repaint);
	init_app_icon();

	load_gl();

	GfxSize initial_px = state.win.get_size_in_pixels();
	gl_viewport(0, 0, initial_px.x, initial_px.y);

	state.renderer.init();

	MaDeviceConfig config = ma::device_config_init(MA_DEVICE_TYPE_PLAYBACK);
	config.playback.format   = MA_FORMAT_F32;
	config.playback.channels = AUDIO_CHANNELS;
	config.sample_rate       = AUDIO_SAMPLE_RATE;
	config.data_callback     = &audio_callback;
	config.p_user_data       = &state.audio;
	$if $feat(EMSCRIPTEN | WASM):
		// 170 ms; audio drops if the page is busy for longer.
		config.period_size_in_frames = 8192;
	$endif

	state.device = mem::new(MaDevice);
	if (ma::device_init(null, &config, state.device) != MA_SUCCESS) return AUDIO_DEVICE_FAILED~;
	if (ma::device_start(state.device) != MA_SUCCESS) return AUDIO_DEVICE_FAILED~;

	$if !$feat(EMSCRIPTEN | WASM):
		state.audio.disk_thread.create(&disk_stream_worker, &state.audio)!;
	$endif
}

fn void init_app_icon()
{
	const int ICON_SZ = 64;
	char[] buf = mem::new_array(char, ICON_SZ * ICON_SZ * 4);
	defer free(buf);

	float[4] sub_offsets = { 0.25f, 0.75f, 0.25f, 0.75f };

	for (int y = 0; y < ICON_SZ; y++)
	{
		for (int x = 0; x < ICON_SZ; x++)
		{
			float accum_r = 0.0f;
			float accum_g = 0.0f;
			float accum_b = 0.0f;
			float accum_a = 0.0f;

			for (int s = 0; s < 4; s++)
			{
				float fx = x + sub_offsets[s];
				float fy = y + sub_offsets[(s + 1) % 4];

				float bg_alpha = coverage(math::hypot(fx - 32.0f, fy - 32.0f), 30.0f);
				if (bg_alpha <= 0.0f) continue;

				float d1 = dist_to_arc(fx, fy, 32.0f, 75.0f, 52.0f, -1.92f, -1.22f);
				float d2 = dist_to_arc(fx, fy, 32.0f, 75.0f, 43.0f, -1.86f, -1.28f);
				float d3 = dist_to_arc(fx, fy, 32.0f, 75.0f, 34.0f, -1.79f, -1.35f);

				float a1 = coverage(d1, 2.4f);
				float a2 = coverage(d2, 2.4f);
				float a3 = coverage(d3, 2.2f);
				float wave_alpha = math::max(a1, a2, a3);

				float r = math::lerp(41.0f, 18.0f, wave_alpha);
				float g = math::lerp(242.0f, 18.0f, wave_alpha);
				float b = math::lerp(11.0f, 18.0f, wave_alpha);

				accum_r += r * bg_alpha;
				accum_g += g * bg_alpha;
				accum_b += b * bg_alpha;
				accum_a += bg_alpha;
			}

			int p = (y * ICON_SZ + x) * 4;
			buf[p + 0] = (char)(accum_r * 0.25f + 0.5f);
			buf[p + 1] = (char)(accum_g * 0.25f + 0.5f);
			buf[p + 2] = (char)(accum_b * 0.25f + 0.5f);
			buf[p + 3] = (char)(accum_a * 0.25f * 255.0f + 0.5f);
		}
	}

	state.win.set_icon(buf.ptr, ICON_SZ, ICON_SZ, RGBA8);
	tray::init(buf, ICON_SZ, ICON_SZ);
}

fn void cleanup_app()
{
	tray::destroy();
	state.audio.stream_lock.lock();
	state.audio.disk_thread_running = false;
	state.audio.buffer_needed.broadcast();
	state.audio.stream_lock.unlock();

	$if !$feat(EMSCRIPTEN | WASM):
		state.audio.disk_thread.join();
	$endif
	state.audio.buffer_needed.destroy();

	if (state.device != null)
	{
		ma::device_uninit(state.device);
		mem::free(state.device);
		state.device = null;
	}

	state.audio.unload();
	mem::free(active_soundfont_path);
	active_soundfont_path = {};

	if (state.audio.rb_initialized)
	{
		ma::audio_ring_buffer_uninit(&state.audio.rb);
		state.audio.rb_initialized = false;
	}
	state.audio.stream_lock.destroy();

	state.playlist.free();

	state.renderer.destroy();

	state.win.destroy();
	gfx::finalize();
}
