module c3aud;
import std;

const sz MAX_FILTER_BYTES = 63;

struct PlaylistItem
{
	uint token;
	String path;
	String name;
	long total_frames;
	bool selected;
}

<* Replaces invalid bytes with U+FFFD. D-Bus aborts the app on invalid UTF-8. *>
fn String copy_valid_utf8(Allocator allocator, String s) => @pool()
{
	DString out;
	out.init(tmem, s.len);
	while (s.len > 0)
	{
		sz read = s.len;
		Char32? c = conv::utf8_to_char32(s.ptr, &read);
		if (catch c)
		{
			out.append_char32(0xFFFD);
			s = s[1..];
			continue;
		}
		out.append_char32(c);
		s = s[read..];
	}
	return out.str_view().copy(allocator);
}

fn void PlaylistItem.rename(&self, String name)
{
	mem::free(self.name);
	self.name = copy_valid_utf8(mem, name);
}

fn void PlaylistItem.free(&self)
{
	mem::free(self.path);
	mem::free(self.name);
}

// Temp allocated.
fn String PlaylistItem.duration_text(&self)
{
	if (self.total_frames <= 1) return "--:--";
	long dur_s = self.total_frames / AUDIO_SAMPLE_RATE;
	return string::tformat("%02d:%02d", dur_s / 60, dur_s % 60);
}

<* Tracks, selection, filter and play order. Knows nothing about audio or UI. *>
struct Playlist
{
	List{PlaylistItem} items;
	uint next_token;
	uint current_token;
	int selected_idx;
	int anchor_idx;

	bool repeat_mode;
	bool shuffle_mode;
	List{int} shuffle_order;
	int shuffle_pos;
	DefaultRandom rng;

	int probe_cursor;
	int unprobed_count;

	bool filter_active;
	DString filter_text;
	List{int} filtered_indices;
}

fn void Playlist.init(&self)
{
	*self = { .next_token = 1, .selected_idx = -1, .anchor_idx = -1 };
	self.items.init(mem);
	self.shuffle_order.init(mem);
	self.filtered_indices.init(mem);
	self.filter_text.init(mem);
	random::seed_entropy(&self.rng);
}

fn void Playlist.free(&self)
{
	foreach (&item : self.items) item.free();
	self.items.free();
	self.shuffle_order.free();
	self.filtered_indices.free();
	self.filter_text.free();
}

fn int Playlist.count(&self) => (int)self.items.len();
fn int Playlist.view_count(&self) => self.filter_active ? (int)self.filtered_indices.len() : self.count();

<* @return "Index of the loaded track, or -1" *>
fn int Playlist.current_index(&self)
{
	if (self.current_token == 0) return -1;
	foreach (int idx, &item : self.items)
	{
		if (item.token == self.current_token) return idx;
	}
	return -1;
}

fn int Playlist.view_to_real_index(&self, int view_idx)
{
	if (view_idx < 0 || view_idx >= self.view_count()) return -1;
	return self.filter_active ? self.filtered_indices[view_idx] : view_idx;
}

fn int Playlist.real_to_view_index(&self, int real_idx)
{
	if (real_idx < 0) return -1;
	if (!self.filter_active) return real_idx;
	return (int)(self.filtered_indices.index_of(real_idx) ?? -1);
}

// ─────────────────────────────────────────────────────────────────────────────
// Filter
// ─────────────────────────────────────────────────────────────────────────────

fn char fold_char(Char32 cp)
{
	switch (cp)
	{
		case 'A'..'Z':                 return (char)(cp + 32);
		case 192..197: case 224..227: return 'a';
		case 200..203: case 232..235: return 'e';
		case 204..207: case 236..239: return 'i';
		case 209:      case 241:      return 'n';
		case 210..214: case 242..246: return 'o';
		case 217..220: case 249..252: return 'u';
		default:
			return (cp <= 255) ? (char)cp : 0;
	}
}

// Temp allocated.
fn String fold_string(String in)
{
	char[] out = mem::talloc_array(char, in.len);
	sz len = 0;
	StringIterator it = in.iterator();
	while (try cp = it.next())
	{
		char fc = fold_char(cp);
		if (fc != 0) out[len++] = fc;
	}
	return (String)out[:len];
}

fn void Playlist.apply_filter(&self) => @pool()
{
	self.filtered_indices.clear();
	String pattern = fold_string(self.filter_text.str_view());

	foreach (int idx, &item : self.items)
	{
		@pool()
		{
			if (fold_string(item.name).contains(pattern)) self.filtered_indices.push(idx);
		};
	}

	if (self.filtered_indices.len() > 0)
	{
		self.select_single(self.filtered_indices[0]);
	}
	else
	{
		self.selected_idx = -1;
		self.anchor_idx = -1;
	}
}

fn void Playlist.clear_filter(&self)
{
	self.filter_active = false;
	self.filter_text.clear();
	self.filtered_indices.clear();
}

<* @return "False if the filter did not change" *>
fn bool Playlist.append_filter(&self, Char32 cp)
{
	sz len = self.filter_text.len();
	self.filter_text.append_char32(cp);
	if (self.filter_text.len() > MAX_FILTER_BYTES)
	{
		self.filter_text.chop(len);
		return false;
	}
	self.filter_active = true;
	self.apply_filter();
	return true;
}

<* @return "False if the filter did not change" *>
fn bool Playlist.backspace_filter(&self)
{
	sz len = self.filter_text.len();
	if (!self.filter_active || len == 0) return false;

	len--;
	while (len > 0 && (self.filter_text[len] & 0xC0) == 0x80) len--;
	self.filter_text.chop(len);
	self.apply_filter();
	return true;
}

// ─────────────────────────────────────────────────────────────────────────────
// Selection
// ─────────────────────────────────────────────────────────────────────────────

fn void Playlist.select_single(&self, int idx)
{
	int count = self.count();
	if (count == 0) return;
	idx = math::clamp(idx, 0, count - 1);

	foreach (int item_idx, &item : self.items) item.selected = item_idx == idx;
	self.selected_idx = idx;
	self.anchor_idx = idx;
}

// Selects everything between the anchor and idx.
fn void Playlist.extend_selection(&self, int idx)
{
	if (self.anchor_idx < 0 || self.anchor_idx >= self.count()) self.anchor_idx = idx;
	int first = math::min(self.anchor_idx, idx);
	int last  = math::max(self.anchor_idx, idx);
	foreach (int item_idx, &item : self.items)
	{
		item.selected = item_idx >= first && item_idx <= last;
	}
	self.selected_idx = idx;
}

fn void Playlist.toggle_selected(&self, int idx)
{
	self.items[idx].selected = !self.items[idx].selected;
	self.selected_idx = idx;
	self.anchor_idx = idx;
}

fn void Playlist.clear_selection(&self)
{
	foreach (&item : self.items) item.selected = false;
	self.selected_idx = -1;
	self.anchor_idx = -1;
}

fn int Playlist.selected_count(&self)
{
	int selected = 0;
	foreach (&item : self.items) if (item.selected) selected++;
	return selected;
}

fn void Playlist.move_selection(&self, int delta, bool extend)
{
	int count = self.view_count();
	if (count == 0) return;

	int cur_view = self.real_to_view_index(self.selected_idx);
	if (cur_view < 0) cur_view = self.real_to_view_index(self.current_index());
	if (cur_view < 0) cur_view = 0;

	int next_real = self.view_to_real_index(math::clamp(cur_view + delta, 0, count - 1));

	if (extend && !self.filter_active)
	{
		self.extend_selection(next_real);
	}
	else
	{
		self.select_single(next_real);
	}
}

// ─────────────────────────────────────────────────────────────────────────────
// Play order
// ─────────────────────────────────────────────────────────────────────────────

fn void Playlist.rebuild_shuffle_order(&self)
{
	int count = self.count();
	self.shuffle_order.clear();
	for (int idx = 0; idx < count; idx++) self.shuffle_order.push(idx);
	for (int idx = count - 1; idx > 0; idx--)
	{
		self.shuffle_order.swap(idx, random::next(&self.rng, idx + 1));
	}
	self.shuffle_pos = (int)(self.shuffle_order.index_of(self.current_index()) ?? 0);
}

fn void Playlist.toggle_shuffle(&self)
{
	self.shuffle_mode = !self.shuffle_mode;
	if (self.shuffle_mode) self.rebuild_shuffle_order();
}

fn int Playlist.shuffle_step(&self, int delta)
{
	int count = self.count();
	if (self.shuffle_order.len() != count) self.rebuild_shuffle_order();
	self.shuffle_pos = (self.shuffle_pos + delta + count) % count;
	return self.shuffle_order[self.shuffle_pos];
}

fn void Playlist.set_current(&self, int idx)
{
	self.current_token = self.items[idx].token;
	self.probe_cursor = (idx + 1) % self.count();
	self.selected_idx = idx;

	if (self.shuffle_mode)
	{
		if (try pos = self.shuffle_order.index_of(idx)) self.shuffle_pos = (int)pos;
	}
}

// ─────────────────────────────────────────────────────────────────────────────
// Metadata
// ─────────────────────────────────────────────────────────────────────────────

fn void Playlist.set_frames(&self, PlaylistItem* item, long frames)
{
	if (item.total_frames == 0) self.unprobed_count--;
	item.total_frames = frames > 0 ? frames : 1;
}

fn void Playlist.probe_next(&self, Time deadline) => @pool()
{
	int count = self.count();
	if (count == 0 || self.unprobed_count <= 0) return;

	int inspected = 0;

	while (inspected < count && self.unprobed_count > 0)
	{
		if (time::now() >= deadline) break;

		int idx = self.probe_cursor % count;
		self.probe_cursor = (idx + 1) % count;
		inspected++;

		PlaylistItem* item = &self.items[idx];
		if (item.total_frames > 0) continue;

		if (try info = audio_probe_file(tmem, item.path))
		{
			self.set_frames(item, info.total_frames);
			if (info.display_name) item.rename(info.display_name);
			log::info("Probed [%d] '%s' -> '%s' (%d frames)", item.token, item.path, item.name, item.total_frames, category: log::CATEGORY_APPLICATION);
		}
		else
		{
			self.set_frames(item, 1);
			log::warn("Probe failed for [%d] '%s'", item.token, item.path, category: log::CATEGORY_APPLICATION);
		}
	}
}

// ─────────────────────────────────────────────────────────────────────────────
// Adding, removing and reordering
// ─────────────────────────────────────────────────────────────────────────────

const String[*] AUDIO_EXTS = {
	"3ga",  "3gp",  "aac", "ac3",  "aif",  "aifc", "aiff", "alac", "amr",  "ape",
	"asf",  "au",   "avi", "dts",  "flac", "flv",  "m2ts", "m4a",  "m4b",  "m4p",
	"m4r",  "m4v",  "mid", "midi", "mka",  "mkv",  "mov",  "mp2",  "mp3",  "mp4",
	"mpc",  "mpeg", "mpg", "oga",  "ogg",  "ogv",  "opus", "ra",   "ram",  "rm",
	"rmvb", "spx",  "tak", "ts",   "tta",  "vob",  "voc",  "wav",  "webm", "wma",
	"wmv",  "wv"
};

fn void Playlist.add_path(&self, String path, int* insert_idx) => @pool()
{
	log::debug("add_path: '%s'", path, category: log::CATEGORY_APPLICATION);
	if (!file::is_dir(path))
	{
		if (self.add_file(path, *insert_idx)) (*insert_idx)++;
		return;
	}

	PathList? files = path::ls(tmem, path::tnew(path), no_dirs: true, recursive: true, relative: false);
	if (catch files) return;
	foreach (file : files)
	{
		if (self.add_file(file, *insert_idx)) (*insert_idx)++;
	}
}

fn bool Playlist.add_file(&self, String path, int insert_idx) => @pool()
{
	if (!has_any_extension(path, &AUDIO_EXTS)) return false;

	String? basename = path.file_tbasename();
	if (catch basename) return false;

	if (self.next_token == 0) self.next_token = 1;

	PlaylistItem item = {
		.token = self.next_token++,
		.path = path.copy(mem),
		.name = copy_valid_utf8(mem, basename)
	};

	int pos = math::clamp(insert_idx, 0, self.count());
	self.items.insert_at(pos, item);
	self.unprobed_count++;
	log::info("Added item: '%s' (token: %d, index: %d)", item.name, item.token, pos, category: log::CATEGORY_APPLICATION);

	self.probe_cursor = math::min(self.probe_cursor, pos);
	if (self.shuffle_mode) self.rebuild_shuffle_order();
	return true;
}

fn void Playlist.remove_at(&self, int idx)
{
	if (idx < 0 || idx >= self.count()) return;
	self.release_item(&self.items[idx]);
	self.items.remove_at(idx);
	self.sync_after_removal();
}

<* Removes the marked tracks, or the focused one if none is marked. *>
fn void Playlist.remove_selected(&self)
{
	if (self.selected_count() == 0)
	{
		self.remove_at(self.selected_idx);
		return;
	}

	foreach (&item : self.items) if (item.selected) self.release_item(item);
	self.items.remove_if(fn bool (PlaylistItem* item) => item.selected);
	self.sync_after_removal();
}

fn void Playlist.release_item(&self, PlaylistItem* item)
{
	if (item.total_frames == 0) self.unprobed_count--;
	if (item.token == self.current_token) self.current_token = 0;
	item.free();
}

fn void Playlist.sync_after_removal(&self)
{
	int remaining = self.count();
	if (remaining == 0)
	{
		self.selected_idx = -1;
	}
	else
	{
		int cur = self.current_index();
		self.selected_idx = (cur >= 0) ? cur : math::clamp(self.selected_idx, 0, remaining - 1);
		self.probe_cursor = math::clamp(self.probe_cursor, 0, remaining);
	}
	self.anchor_idx = self.selected_idx;
	if (self.shuffle_mode) self.rebuild_shuffle_order();
	if (self.filter_active) self.apply_filter();
}

fn void Playlist.reorder_selected(&self, int target_idx) => @pool()
{
	int count = self.count();
	if (count == 0) return;
	target_idx = math::clamp(target_idx, 0, count);

	List{PlaylistItem} moving;
	moving.init(tmem);
	int insert_pos = target_idx;
	foreach (int idx, &item : self.items)
	{
		if (!item.selected) continue;
		moving.push(*item);
		if (idx < target_idx) insert_pos--;
	}
	if (moving.len() == 0) return;

	self.items.remove_if(fn bool (PlaylistItem* item) => item.selected);
	foreach (offset, item : moving) self.items.insert_at(offset + insert_pos, item);

	self.selected_idx = insert_pos;
	self.anchor_idx = insert_pos;
	if (self.shuffle_mode) self.rebuild_shuffle_order();
}
