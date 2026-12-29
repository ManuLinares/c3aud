module c3aud;
import std, tray;

fn bool play_track_index(int idx)
{
	Playlist* playlist = &state.playlist;
	if (idx < 0 || idx >= playlist.count()) return false;

	PlaylistItem* item = &playlist.items[idx];
	if (catch state.audio.play_file(item.path)) return false;

	if (item.total_frames == 0)
	{
		if (try info = audio_probe_file(tmem, item.path))
		{
			if (info.display_name) item.rename(info.display_name);
		}
	}
	playlist.set_frames(item, state.audio.track_frames);
	playlist.set_current(idx);

	ensure_track_visible(idx);
	tray::update_tooltip(tray::APP_NAME, item.name);
	return true;
}

fn void probe_tracks(Time deadline)
{
	// A slow file would break double clicks.
	if (time::now().to_seconds() - state.last_click_time < DOUBLE_CLICK_TIMEOUT_SEC) return;
	$if $feat(EMSCRIPTEN | WASM):
		// Reading a file blocks the audio.
		if (state.audio.is_playing) return;
	$endif
	state.playlist.probe_next(deadline);
}

fn void stop_playback()
{
	state.audio.unload();
	state.playlist.current_token = 0;
}

fn void play_next_track()
{
	Playlist* playlist = &state.playlist;
	int count = playlist.count();
	if (count == 0) return;

	int start_idx = playlist.current_index();
	if (start_idx < 0) start_idx = playlist.selected_idx;

	for (int attempts = 1; attempts <= count; attempts++)
	{
		int target_idx = playlist.shuffle_mode ? playlist.shuffle_step(1) : (start_idx + attempts) % count;
		if (play_track_index(target_idx)) return;
	}

	stop_playback();
}

fn void play_prev_track()
{
	Playlist* playlist = &state.playlist;
	int count = playlist.count();
	if (count == 0) return;

	if (state.audio.is_track_loaded && state.audio.track_cursor > PREV_TRACK_REWIND_THRESHOLD_FRAMES)
	{
		state.audio.seek_absolute(0);
		return;
	}

	if (playlist.shuffle_mode)
	{
		play_track_index(playlist.shuffle_step(-1));
		return;
	}

	int cur = playlist.current_index();
	play_track_index(cur <= 0 ? count - 1 : cur - 1);
}

fn void play_selected_or_first()
{
	Playlist* playlist = &state.playlist;
	if (playlist.view_count() == 0) return;
	int idx = playlist.selected_idx;
	play_track_index(idx >= 0 ? idx : playlist.view_to_real_index(0));
}

fn void toggle_playback()
{
	if (state.audio.is_track_loaded)
	{
		state.audio.toggle();
		return;
	}

	int target_idx = state.playlist.current_index();
	if (target_idx < 0) target_idx = state.playlist.selected_idx;
	if (target_idx < 0) target_idx = 0;
	if (target_idx < state.playlist.count()) play_track_index(target_idx);
}

fn void handle_track_end()
{
	if (!state.audio.track_eof) return;
	if (state.playlist.repeat_mode)
	{
		state.audio.seek_absolute(0);
		state.audio.track_eof = false;
		state.audio.is_playing = true;
	}
	else
	{
		play_next_track();
	}
}

fn void select_track(int idx)
{
	state.playlist.select_single(idx);
	ensure_track_visible(state.playlist.selected_idx);
}

fn void move_selection(int delta)
{
	state.playlist.move_selection(delta, is_shift_down());
	ensure_track_visible(state.playlist.selected_idx);
}

fn void reveal_current_track()
{
	int cur = state.playlist.current_index();
	if (cur < 0) return;
	if (state.playlist.real_to_view_index(cur) < 0) filter_deactivate();
	select_track(cur);
}

fn void remove_track(int idx)
{
	state.playlist.remove_at(idx);
	sync_after_removal();
}

fn void remove_selected_tracks()
{
	state.playlist.remove_selected();
	sync_after_removal();
}

fn void sync_after_removal() @local
{
	if (state.audio.is_track_loaded && state.playlist.current_token == 0) stop_playback();

	UiLayout layout = compute_layout(state.win.get_size());
	int max_scroll = state.playlist.filter_active ? 0 : layout.max_scroll(state.playlist.count());
	state.scroll_row = math::clamp(state.scroll_row, 0, max_scroll);
}

fn void filter_append(Char32 cp)
{
	if (state.playlist.append_filter(cp)) show_filter_result();
}

fn void filter_backspace()
{
	if (state.playlist.backspace_filter()) show_filter_result();
}

fn void show_filter_result() @local
{
	state.scroll_row = 0;
	gfx::wake();
}

fn void filter_deactivate()
{
	state.playlist.clear_filter();
	ensure_track_visible(state.playlist.selected_idx);
	gfx::wake();
}

fn void ensure_track_visible(int idx)
{
	int view_idx = state.playlist.real_to_view_index(idx);
	if (view_idx < 0) return;

	UiLayout layout = compute_layout(state.win.get_size());
	int max_s = layout.max_scroll(state.playlist.view_count());

	if (view_idx < state.scroll_row)
	{
		state.scroll_row = math::clamp(view_idx, 0, max_s);
	}
	else if (view_idx >= state.scroll_row + layout.visible_rows)
	{
		state.scroll_row = math::clamp(view_idx - layout.visible_rows + 1, 0, max_s);
	}
}

fn int drop_target_index(GfxPoint m, UiLayout* layout)
{
	int count = state.playlist.view_count();

	if (count > 0 && layout.playlist_area.contains_point(m))
	{
		int view_idx = layout.track_index_at(m, state.scroll_row, count);
		int real_idx = state.playlist.view_to_real_index(view_idx);
		if (real_idx >= 0) return real_idx;
		if (state.playlist.filter_active)
		{
			return state.playlist.filtered_indices[^1] + 1;
		}
	}
	return state.playlist.count();
}
