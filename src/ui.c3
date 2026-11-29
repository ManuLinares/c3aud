module c3aud;
import std;

const int UI_MARGIN   = 40;
const int ITEM_HEIGHT = 24;
const int ITEM_GAP    = 2;
const int LABEL_GAP   = 12;

enum Color : (Vec4 rgba)
{
	BACKGROUND           { { 0.08f, 0.09f, 0.11f, 0.996f } },
	WHITE                { { 1.0f, 1.0f, 1.0f, 1.0f } },
	ACCENT               { { 0.25f, 0.7f, 0.95f, 1.0f } },
	HIGHLIGHT            { { 0.95f, 0.85f, 0.4f, 1.0f } },
	ACTIVE               { { 0.20f, 0.85f, 0.55f, 1.0f } },

	SLIDER               { { 0.15f, 0.17f, 0.2f, 1.0f } },
	WAVE_AXIS            { { 0.2f, 0.25f, 0.3f, 1.0f } },
	WAVE_IDLE            { { 0.4f, 0.45f, 0.5f, 1.0f } },
	TRANSPORT_BOX        { { 0.08f, 0.09f, 0.11f, 0.85f } },
	BUTTON               { { 0.65f, 0.68f, 0.72f, 1.0f } },
	BUTTON_PLAY          { { 0.92f, 0.93f, 0.95f, 1.0f } },

	ROW                  { { 0.12f, 0.14f, 0.17f, 1.0f } },
	ROW_SELECTED         { { 0.20f, 0.28f, 0.38f, 1.0f } },
	ROW_MOVING           { { 0.28f, 0.38f, 0.48f, 0.8f } },
	ROW_PLAYING          { { 0.18f, 0.28f, 0.22f, 1.0f } },
	ROW_PAUSED           { { 0.13f, 0.20f, 0.16f, 1.0f } },
	ROW_PLAYING_SELECTED { { 0.24f, 0.38f, 0.44f, 1.0f } },
	ROW_PAUSED_SELECTED  { { 0.18f, 0.28f, 0.34f, 1.0f } },

	SCROLLBAR            { { 0.12f, 0.14f, 0.16f, 1.0f } },
	THUMB                { { 0.25f, 0.3f, 0.36f, 1.0f } },
	THUMB_DRAGGED        { { 0.38f, 0.45f, 0.52f, 1.0f } },
	BADGE                { { 0.2f, 0.35f, 0.45f, 0.95f } },
	BADGE_SHADOW         { { 0.04f, 0.05f, 0.06f, 0.6f } },
	FILTER_BAR           { { 0.12f, 0.14f, 0.18f, 0.95f } },
}

// Bands stacked top to bottom; gap is the space above each one.
enum UiRow : (int gap, int height)
{
	TITLE    { 20, 16 },
	WAVE     { 14, 110 },
	STATUS   { 5, GLYPH_H },
	TIMELINE { 12, 14 },
	LABEL    { 12, GLYPH_H },
	LIST     { 12, 0 }, // Height follows the window.
}

macro int row_y(UiRow $row) @const
{
	var $y = $row.gap;
	$for var $i = 0; $i < $row.ordinal; $i++:
		$y += UiRow::values[$i].gap + UiRow::values[$i].height;
	$endfor
	return $y;
}

macro IntRect row_rect(UiRow $row, int width) => { UI_MARGIN, row_y($row), width, $row.height };

enum UiControl : (GfxMouseIcon cursor, GfxPoint hit_pad)
{
	NONE      { NORMAL,        { 0, 0 } },
	VOLUME    { POINTING_HAND, { 10, 8 } },
	STATUS    { POINTING_HAND, { 0, 8 } },
	TIMELINE  { POINTING_HAND, { 0, 4 } },
	SHUFFLE   { POINTING_HAND, { 0, 0 } },
	PREV      { POINTING_HAND, { 0, 0 } },
	PLAY      { POINTING_HAND, { 0, 0 } },
	NEXT      { POINTING_HAND, { 0, 0 } },
	REPEAT    { POINTING_HAND, { 0, 0 } },
	SCROLLBAR { NORMAL,        { 4, 0 } },
	PLAYLIST  { NORMAL,        { 0, 0 } },
}

enum Icon
{
	SHUFFLE,
	PREV,
	PLAY,
	PAUSE,
	NEXT,
	REPEAT,
}

// x is the offset from the center of the row.
enum TransportButton : (UiControl control, Icon icon, int x, int size, int icon_size, Color color)
{
	SHUFFLE { SHUFFLE, SHUFFLE, -115, 36, 28, BUTTON },
	PREV    { PREV,    PREV,     -55, 36, 28, BUTTON },
	PLAY    { PLAY,    PLAY,       0, 44, 44, BUTTON_PLAY },
	NEXT    { NEXT,    NEXT,      55, 36, 28, BUTTON },
	REPEAT  { REPEAT,  REPEAT,   115, 36, 28, BUTTON },
}

struct UiLayout
{
	GfxSize win_sz;

	IntRect title;
	IntRect volume_track;
	IntRect waveform;
	IntRect status_text;
	IntRect timeline_bar;
	IntRect playlist_label;

	IntRect playlist_area;
	int visible_rows;

	IntRect scrollbar_track;
	bool has_scrollbar;

	IntRect filter_bar;
}

fn IntRect centered_rect(GfxPoint center, int w, int h) => { center.x - w / 2, center.y - h / 2, w, h };

fn IntRect TransportButton.rect(self, UiLayout* layout)
{
	GfxPoint center = layout.waveform.center();
	center.x += self.x;
	return centered_rect(center, self.size, self.size);
}

fn bool UiControl.is_hit(self, IntRect r, GfxPoint m)
{
	IntRect padded = { .origin = r.origin - self.hit_pad, .size = r.size + self.hit_pad * 2 };
	return padded.contains_point(m);
}

fn UiLayout compute_layout(GfxSize win_sz)
{
	const int BOTTOM_MARGIN = 20;
	const int VOLUME_W      = 100;
	const int VOLUME_H      = 10;
	const int FILTER_H      = 20;
	const int FILTER_GAP    = 6;
	const int SCROLLBAR_W   = 10;
	const int SCROLLBAR_GAP = 4;

	int content_w = math::max(0, win_sz.x - UI_MARGIN * 2);
	int content_right = UI_MARGIN + content_w;
	int content_bottom = win_sz.y - BOTTOM_MARGIN;

	int list_y = row_y(LIST);
	int list_bottom = content_bottom - (state.playlist.filter_active ? FILTER_H + FILTER_GAP : 0);
	int visible_rows = math::max(1, (list_bottom - list_y) / ITEM_HEIGHT);
	int list_h = visible_rows * ITEM_HEIGHT;
	bool has_scrollbar = state.playlist.view_count() > visible_rows;
	int list_w = content_w - (has_scrollbar ? SCROLLBAR_W + SCROLLBAR_GAP : 0);

	IntRect title = row_rect(TITLE, content_w);
	GfxPoint volume_center = { content_right - VOLUME_W / 2, title.center().y };

	return {
		.win_sz = win_sz,
		.title = title,
		.volume_track = centered_rect(volume_center, VOLUME_W, VOLUME_H),
		.waveform = row_rect(WAVE, content_w),
		.status_text = row_rect(STATUS, content_w),
		.timeline_bar = row_rect(TIMELINE, content_w),
		.playlist_label = row_rect(LABEL, content_w),
		.playlist_area = { UI_MARGIN, list_y, list_w, list_h },
		.visible_rows = visible_rows,
		.scrollbar_track = { content_right - SCROLLBAR_W, list_y, SCROLLBAR_W, list_h - ITEM_GAP },
		.has_scrollbar = has_scrollbar,
		.filter_bar = { UI_MARGIN, content_bottom - FILTER_H, content_w, FILTER_H }
	};
}

fn UiControl control_at(GfxPoint m, UiLayout* layout)
{
	foreach (button : TransportButton::values)
	{
		if (button.control.is_hit(button.rect(layout), m)) return button.control;
	}
	switch
	{
		case UiControl.VOLUME.is_hit(layout.volume_track, m):
			return VOLUME;
		case status_line_hit(m, layout):
			return STATUS;
		case state.audio.is_track_loaded && UiControl.TIMELINE.is_hit(layout.timeline_bar, m):
			return TIMELINE;
		case layout.has_scrollbar && UiControl.SCROLLBAR.is_hit(layout.scrollbar_track, m):
			return SCROLLBAR;
		case UiControl.PLAYLIST.is_hit(layout.playlist_area, m):
			return PLAYLIST;
		default:
			return NONE;
	}
}

fn int UiLayout.max_scroll(&self, int count) => math::max(0, count - self.visible_rows);

// Position of x along the rect, 0 to 1.
fn float rect_frac(IntRect r, int x)
{
	if (r.width <= 0) return 0.0f;
	return math::clamp((float)(x - r.x) / r.width, 0.0f, 1.0f);
}

// Left part of the rect covering frac of its width.
fn IntRect rect_fill(IntRect r, float frac) => { r.x, r.y, (int)(math::clamp(frac, 0.0f, 1.0f) * r.width), r.height };

fn int UiLayout.thumb_height(&self, int count)
{
	const int MIN_THUMB_H = 16;
	return math::max(MIN_THUMB_H, (int)(self.visible_rows / (float)count * self.scrollbar_track.height));
}

fn IntRect UiLayout.scrollbar_thumb(&self, int scroll_row, int count)
{
	int max_s = self.max_scroll(count);
	if (max_s == 0) return {};
	IntRect thumb = self.scrollbar_track;
	thumb.height = self.thumb_height(count);
	int travel = self.scrollbar_track.height - thumb.height;
	thumb.y += (int)(scroll_row / (float)max_s * travel);
	return thumb;
}

fn int UiLayout.scrollbar_scroll_row(&self, int mouse_y, int drag_offset, int count)
{
	int max_s = self.max_scroll(count);
	if (max_s == 0) return 0;
	int travel = self.scrollbar_track.height - self.thumb_height(count);
	if (travel <= 0) return 0;

	int cur_y = mouse_y - self.scrollbar_track.y - drag_offset;
	float frac = math::clamp(cur_y / (float)travel, 0.0f, 1.0f);
	return (int)(frac * max_s + 0.5f);
}

fn int UiLayout.track_index_at(&self, GfxPoint m, int scroll_row, int count)
{
	if (!self.playlist_area.contains_point(m)) return count;
	return math::clamp(scroll_row + (m.y - self.playlist_area.y) / ITEM_HEIGHT, 0, count);
}

fn int UiLayout.drag_target_index(&self, int mouse_y, int scroll_row, int count)
{
	int row = (mouse_y - self.playlist_area.y + ITEM_HEIGHT / 2) / ITEM_HEIGHT;
	return math::clamp(scroll_row + row, 0, count);
}

fn IntRect UiLayout.item_rect(&self, int index, int scroll_row)
{
	IntRect area = self.playlist_area;
	return { area.x, area.y + (index - scroll_row) * ITEM_HEIGHT, area.width, ITEM_HEIGHT - ITEM_GAP };
}

fn IntRect UiLayout.insertion_line_rect(&self, int target_idx, int scroll_row)
{
	const int LINE_H = 3;
	IntRect row = self.item_rect(target_idx, scroll_row);
	return { row.x, row.y - LINE_H / 2, row.width, LINE_H };
}

fn void handle_timeline_drag(GfxPoint m, UiLayout* layout)
{
	if (!state.audio.is_track_loaded || layout.timeline_bar.width <= 0) return;
	if (m.x == state.last_seek_mouse_x) return;

	state.last_seek_mouse_x = m.x;
	state.audio.seek_absolute((long)(rect_frac(layout.timeline_bar, m.x) * state.audio.track_frames));
}

fn void handle_item_drag(GfxPoint m, UiLayout* layout)
{
	const int DRAG_THRESHOLD = 4;
	if (state.playlist.filter_active) return;
	int dx = m.x - state.drag_start_pos.x;
	int dy = m.y - state.drag_start_pos.y;
	if (dx * dx + dy * dy >= DRAG_THRESHOLD * DRAG_THRESHOLD)
	{
		state.drag_active = true;
	}
	if (state.drag_active)
	{
		state.drag_target_idx = layout.drag_target_index(m.y, state.scroll_row, state.playlist.count());
	}
}

fn void handle_drag(GfxPoint m, UiLayout* layout)
{
	switch (state.drag)
	{
		case VOLUME:
			state.audio.volume = rect_frac(layout.volume_track, m.x);
		case TIMELINE:
			handle_timeline_drag(m, layout);
		case SCROLLBAR:
			state.scroll_row = layout.scrollbar_scroll_row(m.y, state.scrollbar_drag_offset, state.playlist.view_count());
		case PLAYLIST:
			handle_item_drag(m, layout);
		default:
			break;
	}
}

fn bool is_reordering() => state.drag == PLAYLIST && state.drag_active;

struct StatusLine
{
	String time;
	String title;
	IntRect time_rect;
	IntRect title_rect;
	int title_max_w;
}

// Strings are temp allocated.
fn StatusLine status_line(UiLayout* layout, PlaylistItem* item)
{
	const int TITLE_GAP = 16;
	long total_f = state.audio.is_track_loaded ? state.audio.track_frames : item.total_frames;
	long cur_s = state.audio.is_track_loaded ? state.audio.track_cursor / AUDIO_SAMPLE_RATE : 0;
	long tot_s = total_f / AUDIO_SAMPLE_RATE;

	String time = string::tformat("%02d:%02d / %02d:%02d", cur_s / 60, cur_s % 60, tot_s / 60, tot_s % 60);
	String title = string::tformat(state.audio.is_playing ? "NOW PLAYING: %s" : "TRACK: %s", item.name);

	IntRect area = layout.status_text;
	int time_w = text_width(time);
	int title_w = text_width(title);
	int title_x = math::max(area.x + time_w + TITLE_GAP, layout.win_sz.x / 2 - title_w / 2);
	int title_max_w = math::max(0, area.x + area.width - title_x);

	return {
		.time = time,
		.title = title,
		.time_rect = { area.x, area.y, time_w, area.height },
		.title_rect = { title_x, area.y, math::min(title_w, title_max_w), area.height },
		.title_max_w = title_max_w
	};
}

fn bool status_line_hit(GfxPoint m, UiLayout* layout)
{
	if (!UiControl.STATUS.is_hit(layout.status_text, m)) return false;
	int cur = state.playlist.current_index();
	if (cur < 0) return false;

	StatusLine line = status_line(layout, &state.playlist.items[cur]);
	return UiControl.STATUS.is_hit(line.time_rect, m) || UiControl.STATUS.is_hit(line.title_rect, m);
}

fn void update_cursor(UiControl hovered)
{
	UiControl control = state.drag != NONE ? state.drag : hovered;
	if (control.cursor == state.cursor_icon) return;
	state.cursor_icon = control.cursor;
	state.win.set_mouse_standard(control.cursor);
}

fn void begin_scrollbar_drag(GfxPoint m, UiLayout* layout)
{
	IntRect thumb = layout.scrollbar_thumb(state.scroll_row, state.playlist.view_count());
	bool on_thumb = m.y >= thumb.y && m.y <= thumb.y + thumb.height;
	state.drag = SCROLLBAR;
	state.scrollbar_drag_offset = on_thumb ? m.y - thumb.y : thumb.height / 2;
	if (!on_thumb) handle_drag(m, layout);
}

fn void handle_track_click(GfxPoint m, int idx)
{
	state.drag = NONE;
	state.drag_active = false;

	switch
	{
		case idx < 0:
			state.playlist.clear_selection();
		case gfx::is_key_down(CONTROL_L) || gfx::is_key_down(CONTROL_R):
			state.playlist.toggle_selected(idx);
		case is_shift_down():
			state.playlist.extend_selection(idx);
			ensure_track_visible(idx);
		default:
			state.drag = PLAYLIST;
			state.drag_start_pos = m;
			state.drag_source_idx = idx;
			state.drag_target_idx = idx;
			if (!state.playlist.items[idx].selected) select_track(idx);
	}
}

fn void handle_mouse_click(GfxPoint m, GfxMouseButton button, UiLayout* layout)
{
	UiControl control = control_at(m, layout);
	int track_idx = state.playlist.view_to_real_index(layout.track_index_at(m, state.scroll_row, state.playlist.view_count()));

	if (button == MIDDLE && track_idx >= 0) remove_track(track_idx);
	if (button != LEFT) return;

	switch (control)
	{
		case NONE:
			break;
		case VOLUME:
		case TIMELINE:
			state.drag = control;
			state.last_seek_mouse_x = -1;
			handle_drag(m, layout);
		case STATUS:
			reveal_current_track();
		case SHUFFLE:
			state.playlist.toggle_shuffle();
		case PREV:
			play_prev_track();
		case PLAY:
			toggle_playback();
		case NEXT:
			play_next_track();
		case REPEAT:
			state.playlist.repeat_mode = !state.playlist.repeat_mode;
		case SCROLLBAR:
			begin_scrollbar_drag(m, layout);
		case PLAYLIST:
			handle_track_click(m, track_idx);
	}
}

fn void handle_track_release(int idx)
{
	select_track(idx);

	double now = time::now().to_seconds();
	if (idx == state.last_clicked_idx && now - state.last_click_time < DOUBLE_CLICK_TIMEOUT_SEC)
	{
		play_track_index(idx);
		state.last_click_time = 0.0;
		return;
	}
	state.last_click_time = now;
	state.last_clicked_idx = idx;
}

fn void handle_mouse_release()
{
	switch
	{
		case is_reordering():
			state.playlist.reorder_selected(state.drag_target_idx);
		case state.drag == PLAYLIST:
			handle_track_release(state.drag_source_idx);
		default:
			break;
	}
	state.drag = NONE;
	state.drag_active = false;
}

fn void draw_oscilloscope(UiLayout* layout)
{
	GfxSize win_sz = layout.win_sz;
	IntRect wave = layout.waveform;
	float center_y = wave.center().y;
	float amplitude = wave.height * 0.5f;

	Vec2[*] axis = { to_ndc(win_sz, wave.x, center_y), to_ndc(win_sz, wave.max().x, center_y) };
	draw_lines(axis[..], WAVE_AXIS, GL_LINES);

	Vec2[SCOPE_SIZE] pts;
	uint start_idx = state.audio.scope_write_idx;
	foreach (uint i, &pt : pts)
	{
		float sample = state.audio.scope_buffer[(start_idx + i) % SCOPE_SIZE];
		float px = wave.x + (float)i / (SCOPE_SIZE - 1) * wave.width;
		float py = center_y - math::clamp(sample, -1.0f, 1.0f) * amplitude;
		*pt = to_ndc(win_sz, px, py);
	}
	draw_lines(pts[..], state.audio.is_playing ? ACTIVE : WAVE_IDLE, GL_LINE_STRIP);
}

fn void draw_ui(GfxPoint mouse, UiControl hovered, UiLayout* layout)
{
	draw_header(layout);
	draw_timeline(layout);
	draw_transport(hovered, layout);
	draw_playlist_label(layout);
	draw_playlist(layout);
	if (layout.has_scrollbar) draw_scrollbar(layout);
	if (is_reordering()) draw_drag_badge(mouse, layout);
	if (state.playlist.filter_active) draw_filter_bar(layout);
	flush_text();
}

fn void draw_slider(GfxSize win_sz, IntRect track, float frac)
{
	draw_rect(win_sz, track, SLIDER);
	IntRect fill = rect_fill(track, frac);
	if (fill.width > 0) draw_rect(win_sz, fill, ACCENT);
}

fn void draw_header(UiLayout* layout)
{
	const int TEXT_GAP = 6;
	GfxSize win_sz = layout.win_sz;
	draw_text(win_sz, "C3 AUDIO STATION", ...layout.title.origin, TITLE);

	String volume = string::tformat("VOL: %3d%%", (int)(state.audio.volume * 100.0f));
	IntRect track = layout.volume_track;
	draw_text(win_sz, volume, track.x - text_width(volume) - TEXT_GAP, track.center().y - GLYPH_H / 2, BODY);
	draw_slider(win_sz, track, state.audio.volume);
}

fn void draw_timeline(UiLayout* layout)
{
	GfxSize win_sz = layout.win_sz;
	bool has_progress = state.audio.is_track_loaded && state.audio.track_frames > 0;
	draw_slider(win_sz, layout.timeline_bar, has_progress ? state.audio.track_cursor / (float)state.audio.track_frames : 0.0f);

	int current_idx = state.playlist.current_index();
	if (current_idx < 0) return;

	StatusLine line = status_line(layout, &state.playlist.items[current_idx]);
	draw_text(win_sz, line.time, line.time_rect.x, line.time_rect.y, TIME);
	draw_text(win_sz, line.title, line.title_rect.x, line.title_rect.y, HIGHLIGHT, line.title_max_w);
}

fn void draw_transport(UiControl hovered, UiLayout* layout)
{
	const int BOX_W  = 280;
	const int BOX_H  = 52;
	const int MARK_W = 4;
	const int MARK_H = 3;
	const int MARK_Y = 12;

	GfxSize win_sz = layout.win_sz;
	draw_rect(win_sz, centered_rect(layout.waveform.center(), BOX_W, BOX_H), TRANSPORT_BOX);

	foreach (button : TransportButton::values)
	{
		bool active = (button == SHUFFLE && state.playlist.shuffle_mode) || (button == REPEAT && state.playlist.repeat_mode);
		Icon icon = button == PLAY && state.audio.is_playing ? PAUSE : button.icon;
		Color color = active ? ACTIVE : hovered == button.control ? WHITE : button.color;

		IntRect rect = button.rect(layout);
		draw_icon(win_sz, icon, rect, button.icon_size, color);
		if (active)
		{
			GfxPoint center = rect.center();
			draw_rect(win_sz, { center.x - MARK_W / 2, center.y + MARK_Y, MARK_W, MARK_H }, color);
		}
	}
}

fn void draw_playlist_label(UiLayout* layout)
{
	const int COUNT_X = 56;
	GfxSize win_sz = layout.win_sz;
	GfxPoint pos = layout.playlist_label.origin;
	draw_text(win_sz, "PLAYLIST", ...pos, LABEL);

	String count = state.playlist.filter_active
		? string::tformat("[%d/%d]", state.playlist.filtered_indices.len(), state.playlist.count())
		: string::tformat("[%d]", state.playlist.count());
	pos.x += COUNT_X;
	draw_text(win_sz, count, ...pos, COUNT);

	if (state.playlist.unprobed_count > 0)
	{
		pos.x += text_width(count) + LABEL_GAP;
		draw_text(win_sz, string::tformat("PROBING: %d", state.playlist.unprobed_count), ...pos, HIGHLIGHT);
	}
}

fn void draw_playlist(UiLayout* layout)
{
	const int MARK_W = 6;
	const int MARK_H = 7;
	GfxSize win_sz = layout.win_sz;
	int count = state.playlist.view_count();
	if (count == 0)
	{
		const String EMPTY_MSG = "DROP AUDIO FILES OR FOLDERS ANYWHERE TO ADD TO PLAYLIST";
		int list_y = layout.playlist_area.y;
		int text_y = (list_y + layout.filter_bar.max().y - GLYPH_H) / 2;
		draw_text(win_sz, EMPTY_MSG, (win_sz.x - text_width(EMPTY_MSG)) / 2, text_y, HINT);
	}

	int current_idx = state.playlist.current_index();
	int end_idx = math::min(count, state.scroll_row + layout.visible_rows);
	for (int i = state.scroll_row; i < end_idx; i++)
	{
		int real_idx = state.playlist.view_to_real_index(i);
		if (real_idx < 0) continue;
		draw_track(win_sz, layout.item_rect(i, state.scroll_row), real_idx, real_idx == current_idx);
	}

	bool is_dropping = state.drop_insert_idx >= 0;
	if (!is_reordering() && !is_dropping) return;

	int target_idx = state.drag_target_idx;
	if (is_dropping)
	{
		target_idx = state.playlist.real_to_view_index(state.drop_insert_idx);
		if (target_idx < 0) target_idx = count;
	}
	int target_row = target_idx - state.scroll_row;
	if (target_row >= 0 && target_row <= layout.visible_rows)
	{
		IntRect line = layout.insertion_line_rect(target_idx, state.scroll_row);
		draw_rect(win_sz, line, ACCENT);
		draw_rect(win_sz, centered_rect({ line.x, line.center().y }, MARK_W, MARK_H), HIGHLIGHT);
	}
}

fn Color track_color(bool is_current, bool is_selected)
{
	bool playing = state.audio.is_playing;
	switch
	{
		case is_selected && is_reordering():
			return ROW_MOVING;
		case is_current && is_selected:
			return playing ? ROW_PLAYING_SELECTED : ROW_PAUSED_SELECTED;
		case is_current:
			return playing ? ROW_PLAYING : ROW_PAUSED;
		case is_selected:
			return ROW_SELECTED;
		default:
			return ROW;
	}
}

fn void draw_track(GfxSize win_sz, IntRect r, int idx, bool is_current)
{
	const int TEXT_Y     = 4;
	const int NUM_X      = 8;
	const int NAME_X     = 40;
	const int DURATION_W = 38;
	const int NAME_GAP   = 10;

	PlaylistItem* item = &state.playlist.items[idx];
	draw_rect(win_sz, r, track_color(is_current, item.selected));

	TextStyle style = BODY;
	if (is_current) style = state.audio.is_playing ? TRACK_PLAYING : TRACK_PAUSED;

	int text_y = r.y + TEXT_Y;
	int name_w = math::max(0, r.width - (NAME_X + DURATION_W + NAME_GAP));
	draw_text(win_sz, string::tformat("%d.", idx + 1), r.x + NUM_X, text_y, style);
	draw_text(win_sz, item.name, r.x + NAME_X, text_y, style, name_w);
	draw_text(win_sz, item.duration_text(), r.x + r.width - DURATION_W, text_y, DURATION);
}

fn void draw_scrollbar(UiLayout* layout)
{
	draw_rect(layout.win_sz, layout.scrollbar_track, SCROLLBAR);
	IntRect thumb = layout.scrollbar_thumb(state.scroll_row, state.playlist.view_count());
	draw_rect(layout.win_sz, thumb, state.drag == SCROLLBAR ? THUMB_DRAGGED : THUMB);
}

fn void draw_drag_badge(GfxPoint mouse, UiLayout* layout)
{
	const GfxSize SIZE      = { 200, 22 };
	const GfxPoint TEXT_POS = { 8, 4 };
	const GfxPoint SHADOW   = { 2, 2 };
	const int CURSOR_GAP    = 12;
	const int WINDOW_GAP    = 10;

	GfxSize win_sz = layout.win_sz;
	int selected = state.playlist.selected_count();

	String label = "Moving 1 track";
	if (selected > 1)
	{
		label = string::tformat("Moving %d tracks", selected);
	}
	else if (state.drag_source_idx < state.playlist.count())
	{
		label = string::tformat("Moving: %s", state.playlist.items[state.drag_source_idx].name);
	}

	IntRect badge = {
		math::clamp(mouse.x + CURSOR_GAP, 0, win_sz.x - SIZE.x - WINDOW_GAP),
		math::clamp(mouse.y - CURSOR_GAP, 0, win_sz.y - SIZE.y - WINDOW_GAP),
		...SIZE
	};
	draw_rect(win_sz, badge + SHADOW, BADGE_SHADOW);
	draw_rect(win_sz, badge, BADGE);
	draw_text(win_sz, label, ...(badge.origin + TEXT_POS), BADGE);
}

fn void draw_filter_bar(UiLayout* layout)
{
	const int MARK_W = 3;
	const GfxPoint TEXT_POS = { 8, 3 };
	GfxSize win_sz = layout.win_sz;
	IntRect bar = layout.filter_bar;
	draw_rect(win_sz, bar, FILTER_BAR);
	draw_rect(win_sz, { bar.x, bar.y, MARK_W, bar.height }, ACCENT);

	String label = string::tformat("SEARCH: %s_", state.playlist.filter_text);
	GfxPoint pos = bar.origin + TEXT_POS;
	draw_text(win_sz, label, ...pos, HIGHLIGHT);

	if (state.playlist.view_count() == 0)
	{
		pos.x += text_width(label) + LABEL_GAP;
		draw_text(win_sz, "(NO MATCHES)", ...pos, ERROR);
	}
}

const int ICON_CELL    = 64;
const int ICON_SLOTS   = 8;
const int ICON_ATLAS_W = ICON_SLOTS * ICON_CELL;
const float ICON_UV_W = 1.0f / ICON_SLOTS;

fn float dist_pt_to_segment(float px, float py, float x0, float y0, float x1, float y1)
{
	float dx = x1 - x0;
	float dy = y1 - y0;
	float l2 = dx * dx + dy * dy;
	if (l2 <= 0.0001f) return math::hypot(px - x0, py - y0);
	float t = math::clamp(((px - x0) * dx + (py - y0) * dy) / l2, 0.0f, 1.0f);
	return math::hypot(px - (x0 + t * dx), py - (y0 + t * dy));
}

fn float dist_pt_to_triangle(float px, float py, float x0, float y0, float x1, float y1, float x2, float y2)
{
	float d0 = (px - x0) * (y1 - y0) - (py - y0) * (x1 - x0);
	float d1 = (px - x1) * (y2 - y1) - (py - y1) * (x2 - x1);
	float d2 = (px - x2) * (y0 - y2) - (py - y2) * (x0 - x2);
	bool has_neg = (d0 < 0.0f) || (d1 < 0.0f) || (d2 < 0.0f);
	bool has_pos = (d0 > 0.0f) || (d1 > 0.0f) || (d2 > 0.0f);
	if (!(has_neg && has_pos)) return 0.0f;

	float e0 = dist_pt_to_segment(px, py, x0, y0, x1, y1);
	float e1 = dist_pt_to_segment(px, py, x1, y1, x2, y2);
	float e2 = dist_pt_to_segment(px, py, x2, y2, x0, y0);
	return math::min(e0, e1, e2);
}

fn float dist_to_arc(float px, float py, float cx, float cy, float r, float a_min, float a_max)
{
	float dx = px - cx;
	float dy = py - cy;
	float angle = math::atan2(dy, dx);
	if (angle >= a_min && angle <= a_max)
	{
		return math::abs(math::hypot(dx, dy) - r);
	}
	float p0x = cx + r * math::cos(a_min);
	float p0y = cy + r * math::sin(a_min);
	float p1x = cx + r * math::cos(a_max);
	float p1y = cy + r * math::sin(a_max);
	return math::min(math::hypot(px - p0x, py - p0y), math::hypot(px - p1x, py - p1y));
}

// Antialiased coverage of a shape reaching `extent` from the line or point at distance `dist`.
fn float coverage(float dist, float extent = 0.0f) => math::clamp(0.5f + (extent - dist), 0.0f, 1.0f);

// Coverage of an icon at a point of its ICON_CELL square.
fn float icon_alpha(Icon icon, float fx, float fy)
{
	switch (icon)
	{
		case SHUFFLE:
			float d1  = dist_pt_to_segment(fx, fy, 14.0f, 46.0f, 24.0f, 46.0f);
			float d2  = dist_pt_to_segment(fx, fy, 24.0f, 46.0f, 38.0f, 18.0f);
			float d3  = dist_pt_to_segment(fx, fy, 38.0f, 18.0f, 46.0f, 18.0f);

			float d4  = dist_pt_to_segment(fx, fy, 14.0f, 18.0f, 24.0f, 18.0f);
			float d5a = dist_pt_to_segment(fx, fy, 24.0f, 18.0f, 27.0f, 24.0f);
			float d5b = dist_pt_to_segment(fx, fy, 35.0f, 40.0f, 38.0f, 46.0f);
			float d6  = dist_pt_to_segment(fx, fy, 38.0f, 46.0f, 46.0f, 46.0f);

			float a1  = dist_pt_to_segment(fx, fy, 41.0f, 11.0f, 48.0f, 18.0f);
			float a2  = dist_pt_to_segment(fx, fy, 41.0f, 25.0f, 48.0f, 18.0f);
			float a3  = dist_pt_to_segment(fx, fy, 41.0f, 39.0f, 48.0f, 46.0f);
			float a4  = dist_pt_to_segment(fx, fy, 41.0f, 53.0f, 48.0f, 46.0f);

			float md = math::min(d1, d2, d3, d4, d5a, d5b, d6);
			float ma = math::min(a1, a2, a3, a4);
			return coverage(math::min(md, ma), 2.5f);

		case PREV:
			if (fx >= 14.0f && fx <= 20.0f && fy >= 16.0f && fy <= 48.0f) return 1.0f;
			float tri = dist_pt_to_triangle(fx, fy, 48.0f, 16.0f, 22.0f, 32.0f, 48.0f, 48.0f);
			return coverage(tri);

		case PLAY:
			float a_circ = coverage(math::hypot(fx - 32.0f, fy - 32.0f), 30.0f);
			float tri_in = dist_pt_to_triangle(fx, fy, 26.0f, 20.0f, 44.0f, 32.0f, 26.0f, 44.0f);
			return a_circ * math::min(tri_in, 1.0f);

		case PAUSE:
			float a_circ = coverage(math::hypot(fx - 32.0f, fy - 32.0f), 30.0f);
			bool in_bar1 = (fx >= 23.0f && fx <= 29.0f && fy >= 21.0f && fy <= 43.0f);
			bool in_bar2 = (fx >= 35.0f && fx <= 41.0f && fy >= 21.0f && fy <= 43.0f);
			return in_bar1 || in_bar2 ? 0.0f : a_circ;

		case NEXT:
			if (fx >= 44.0f && fx <= 50.0f && fy >= 16.0f && fy <= 48.0f) return 1.0f;
			float tri = dist_pt_to_triangle(fx, fy, 16.0f, 16.0f, 42.0f, 32.0f, 16.0f, 48.0f);
			return coverage(tri);

		case REPEAT:
			float top_d = dist_pt_to_segment(fx, fy, 22.0f, 19.0f, 44.0f, 19.0f);
			float rgt_d = dist_pt_to_segment(fx, fy, 48.0f, 23.0f, 48.0f, 41.0f);
			float bot_d = dist_pt_to_segment(fx, fy, 44.0f, 45.0f, 26.0f, 45.0f);
			float lft_d = dist_pt_to_segment(fx, fy, 16.0f, 23.0f, 16.0f, 41.0f);

			float c_tr = math::abs(math::hypot(fx - 44.0f, fy - 23.0f) - 4.0f);
			float c_tl = math::abs(math::hypot(fx - 20.0f, fy - 23.0f) - 4.0f);
			float c_bl = math::abs(math::hypot(fx - 20.0f, fy - 41.0f) - 4.0f);
			float c_br = math::abs(math::hypot(fx - 44.0f, fy - 41.0f) - 4.0f);

			float min_track = math::min(top_d, rgt_d, bot_d, lft_d);
			if (fx >= 44.0f && fy <= 23.0f) min_track = c_tr;
			if (fx <= 20.0f && fy <= 23.0f) min_track = c_tl;
			if (fx <= 20.0f && fy >= 41.0f) min_track = c_bl;
			if (fx >= 44.0f && fy >= 41.0f) min_track = c_br;

			float ra1 = dist_pt_to_segment(fx, fy, 38.0f, 39.0f, 26.0f, 45.0f);
			float ra2 = dist_pt_to_segment(fx, fy, 38.0f, 51.0f, 26.0f, 45.0f);
			float min_arr = math::min(ra1, ra2);

			return coverage(math::min(min_track, min_arr), 2.5f);
	}
}

fn void init_icons()
{
	char[] buf = mem::new_array(char, ICON_ATLAS_W * ICON_CELL * RGBA_BYTES);
	defer free(buf);

	foreach (icon : Icon::values)
	{
		for (int y = 0; y < ICON_CELL; y++)
		{
			for (int x = 0; x < ICON_CELL; x++)
			{
				int p = (y * ICON_ATLAS_W + icon.ordinal * ICON_CELL + x) * RGBA_BYTES;
				buf[p:3] = 255;
				buf[p + 3] = (char)(icon_alpha(icon, x + 0.5f, y + 0.5f) * 255.0f);
			}
		}
	}

	state.renderer.icon_tex = create_texture(buf, ICON_ATLAS_W, ICON_CELL, GL_LINEAR);
}

fn void draw_icon(GfxSize win_sz, Icon icon, IntRect r, float size, Color color)
{
	GfxPoint center = r.center();
	float half_sz = size * 0.5f;
	Vec2 p0 = to_ndc(win_sz, center.x - half_sz, center.y - half_sz);
	Vec2 p1 = to_ndc(win_sz, center.x + half_sz, center.y + half_sz);

	float u0 = icon.ordinal * ICON_UV_W;
	float u1 = u0 + ICON_UV_W;

	char[4] col = pack_color(color.rgba);

	TextVertex[*] quad = {
		{ p0,             { u0, 0 }, col },
		{ { p0.x, p1.y }, { u0, 1 }, col },
		{ { p1.x, p0.y }, { u1, 0 }, col },
		{ { p1.x, p0.y }, { u1, 0 }, col },
		{ { p0.x, p1.y }, { u0, 1 }, col },
		{ p1,             { u1, 1 }, col }
	};

	draw_textured(state.renderer.icon_tex, &quad);
}
