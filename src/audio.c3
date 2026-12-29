module c3aud;
import std, miniaudio::ma, avutil, swresample, avcodec, avformat, tsf, tml, tray;

String active_soundfont_path;

fn String? resolve_soundfont_path() => @pool()
{
	if (state.soundfont_cli_path && file::exists(state.soundfont_cli_path))
	{
		return state.soundfont_cli_path.copy(mem);
	}

	String[*] defaults = {
		"/usr/share/soundfonts/OPL-3_FM_128M.sf2.sf2",
		"/usr/share/soundfonts/FluidR3_GM.sf2"
	};
	foreach (p : defaults)
	{
		if (file::exists(p)) return p.copy(mem);
	}

	PathList list = path::ls(tmem, path::tnew("/usr/share/soundfonts"), no_dirs: true, mask: "*.sf2", recursive: true, relative: false)!;
	return list.first()!.copy(mem);
}

fn String? get_soundfont()
{
	if (active_soundfont_path) return active_soundfont_path;
	active_soundfont_path = resolve_soundfont_path()!;
	log::info("Selected SoundFont: '%s'", active_soundfont_path, category: log::CATEGORY_AUDIO);
	return active_soundfont_path;
}

const uint AUDIO_SAMPLE_RATE    = 48000;
const uint AUDIO_CHANNELS       = 2;
const uint AUDIO_FRAME_BYTES    = AUDIO_CHANNELS * float::size;
const uint RING_BUFFER_FRAMES   = AUDIO_SAMPLE_RATE * 2;
const double SAMPLES_PER_MS     = AUDIO_SAMPLE_RATE / (double)time::MS;
const long PREV_TRACK_REWIND_THRESHOLD_FRAMES = 3 * AUDIO_SAMPLE_RATE;

const uint SCOPE_SIZE  = 1024;
const uint SCOPE_HISTORY = 32768;
const int AVSEEK_FLAG_BACKWARD = 1;

interface AudioDecoder
{
	fn long frame_count();
	fn void seek(long frame_target);
	fn long read(float* out, long frames_to_read);
	fn void close();
}

struct FfmpegDecoder (AudioDecoder)
{
	AVFormatContext* fmt_ctx;
	AVCodecContext* codec_ctx;
	SwrContext* swr_ctx;
	AVPacket* pkt;
	AVFrame* frame;
	int stream_idx;
	long total_frames;
	bool eof_reached;
}

struct MidiDecoder (AudioDecoder)
{
	Tsf* synth;
	TmlMessage* messages;
	TmlMessage* current_msg;
	long total_frames;
	long current_frame;
	bool eof_reached;
}

tlocal int log_print_prefix = 1;
tlocal ZString active_ffmpeg_path = null;

fn void custom_av_log_callback(void* avcl, int level, ZString fmt, CVaList vl)
{
	if (level > avutil::av_log_get_level()) return;

	char[1024] line;
	int print_prefix = log_print_prefix;
	int ret = avutil::av_log_format_line2(avcl, level, fmt, vl, &line[0], line.len, &print_prefix);
	log_print_prefix = print_prefix;

	if (ret > 0)
	{
		String msg = ((ZString)&line[0]).str_view().trim_right();
		if (!msg) return;

		if (active_ffmpeg_path != null)
		{
			log::warn("[%s] %s", active_ffmpeg_path, msg, category: log::CATEGORY_AUDIO);
		}
		else
		{
			log::warn("%s", msg, category: log::CATEGORY_AUDIO);
		}
	}
}

// ─────────────────────────────────────────────────────────────────────────────
// Format Helpers
// ─────────────────────────────────────────────────────────────────────────────

fn bool has_any_extension(String path, String[] extensions)
{
	String ext = ((Path)path).extension() ?? "";
	foreach (candidate : extensions)
	{
		if (ext.compare_to_ignore_case(candidate) == 0) return true;
	}
	return false;
}

fn bool is_midi_path(String path) => has_any_extension(path, { "mid", "midi" });

// ─────────────────────────────────────────────────────────────────────────────
// MIDI Backend
// ─────────────────────────────────────────────────────────────────────────────

fn long midi_calculate_frames(TmlMessage* msgs)
{
	uint time_len_ms = 0;
	tml::get_info(msgs, null, null, null, null, &time_len_ms);
	return (long)(time_len_ms * SAMPLES_PER_MS);
}

fn void midi_dispatch(Tsf* synth, TmlMessage* msg, bool play_notes)
{
	switch (msg.type)
	{
		case NOTE_ON:
			if (play_notes) tsf::channel_note_on(synth, msg.channel, msg.key, msg.velocity / 127.0f);
		case NOTE_OFF:
			if (play_notes) tsf::channel_note_off(synth, msg.channel, msg.key);
		case PROGRAM_CHANGE:
			tsf::channel_set_presetnumber(synth, msg.channel, msg.program(), msg.channel == 9 ? 1 : 0);
		case CONTROL_CHANGE:
			tsf::channel_midi_control(synth, msg.channel, msg.control(), msg.control_value());
		case PITCH_BEND:
			tsf::channel_set_pitchwheel(synth, msg.channel, msg.pitch_bend);
		default:
			break;
	}
}

fn MidiDecoder*? midi_decoder_open(String path) => @pool()
{
	TmlMessage* msgs = tml::load_filename(path.zstr_tcopy()) ?: NOT_FOUND~!;
	defer catch tml::free(msgs);

	String? sf = get_soundfont();
	if (catch err = sf)
	{
		log::error("No valid .sf2 SoundFont found", category: log::CATEGORY_AUDIO);
		return err~;
	}

	Tsf* synth = tsf::load_filename(sf.zstr_tcopy());
	if (synth == null)
	{
		log::error("Failed to load SoundFont '%s'", sf, category: log::CATEGORY_AUDIO);
		return NOT_FOUND~;
	}

	tsf::set_output(synth, STEREO_INTERLEAVED, AUDIO_SAMPLE_RATE, 0.0f);

	int total_notes = 0;
	uint time_len_ms = 0;
	tml::get_info(msgs, null, null, &total_notes, null, &time_len_ms);
	log::info("Loaded MIDI '%s' (len: %d ms, notes: %d)", path, time_len_ms, total_notes, category: log::CATEGORY_AUDIO);

	return mem::new(MidiDecoder, {
		.synth = synth,
		.messages = msgs,
		.current_msg = msgs,
		.total_frames = midi_calculate_frames(msgs)
	});
}

fn long MidiDecoder.frame_count(&self) @dynamic => self.total_frames;

fn void MidiDecoder.close(&self) @dynamic
{
	tsf::close(self.synth);
	tml::free(self.messages);
	mem::free(self);
}

fn void MidiDecoder.advance_messages(&self, bool play_notes)
{
	uint cur_ms = (uint)(self.current_frame / SAMPLES_PER_MS);
	while (self.current_msg != null && self.current_msg.time <= cur_ms)
	{
		midi_dispatch(self.synth, self.current_msg, play_notes);
		self.current_msg = self.current_msg.next;
	}
}

fn void MidiDecoder.seek(&self, long frame_target) @dynamic
{
	tsf::reset(self.synth);
	self.current_frame = frame_target;
	self.current_msg = self.messages;
	self.advance_messages(false);
	self.eof_reached = false;
}

fn long MidiDecoder.read(&self, float* out, long frames_to_read) @dynamic
{
	const long BLOCK_SIZE = 64;
	if (self.eof_reached) return 0;

	long frames_rendered = 0;
	while (frames_rendered < frames_to_read)
	{
		long block = math::min(frames_to_read - frames_rendered, BLOCK_SIZE);
		self.advance_messages(true);
		tsf::render_float(self.synth, out + frames_rendered * AUDIO_CHANNELS, (int)block, 0);

		frames_rendered += block;
		self.current_frame += block;

		if (self.current_msg == null && self.current_frame >= self.total_frames && tsf::active_voice_count(self.synth) == 0)
		{
			self.eof_reached = true;
			break;
		}
	}
	return frames_rendered;
}

// ─────────────────────────────────────────────────────────────────────────────
// FFmpeg Backend
// ─────────────────────────────────────────────────────────────────────────────

fn AVFormatContext*? ffmpeg_open_context(String path) => @pool()
{
	ZString zpath = path.zstr_tcopy();
	active_ffmpeg_path = zpath;
	defer active_ffmpeg_path = null;

	AVFormatContext* fmt = null;
	if (avformat::open_input(&fmt, zpath, null, null) >= 0) return fmt;

	String ext = ((Path)path).extension()!;
	void* input_format = avformat::av_find_input_format(ext.to_lower_tcopy().zstr_tcopy()) ?: NOT_FOUND~!;
	if (avformat::open_input(&fmt, zpath, input_format, null) < 0) return NOT_FOUND~;
	return fmt;
}

fn long ffmpeg_stream_frames(AVFormatContext* fmt, AVStream* stream)
{
	if (stream != null && stream.duration > 0 && stream.time_base.den > 0)
	{
		double sec = (double)stream.duration * stream.time_base.num / stream.time_base.den;
		return (long)(sec * AUDIO_SAMPLE_RATE);
	}
	if (fmt != null && fmt.duration > time::DURATION_ZERO)
	{
		double sec = fmt.duration.to_sec();
		return (long)(sec * AUDIO_SAMPLE_RATE);
	}
	return 0;
}

fn FfmpegDecoder*? ffmpeg_decoder_open(String path) => @pool()
{
	AVFormatContext* fmt = ffmpeg_open_context(path)!;
	defer catch avformat::close_input(&fmt);

	if (avformat::find_stream_info(fmt, null) < 0) return NOT_FOUND~;

	AVCodec* codec = null;
	int stream_idx = avformat::av_find_best_stream(fmt, AVMEDIA_TYPE_AUDIO, -1, -1, &codec, 0);
	if (stream_idx < 0 || codec == null) return NOT_FOUND~;

	AVStream* stream = fmt.streams[stream_idx];
	AVCodecContext* codec_ctx = avcodec::alloc_context3(codec) ?: NOT_FOUND~!;
	defer catch avcodec::free_context(&codec_ctx);

	if (avcodec::parameters_to_context(codec_ctx, stream.codecpar) < 0) return NOT_FOUND~;
	if (avcodec::open2(codec_ctx, codec, null) < 0) return NOT_FOUND~;

	AVChannelLayout out_layout;
	avutil::av_channel_layout_default(&out_layout, AUDIO_CHANNELS);

	SwrContext* swr = null;
	defer catch swresample::swr_free(&swr);
	int ret = swresample::swr_alloc_set_opts2(
		&swr,
		&out_layout,
		AV_SAMPLE_FMT_FLT,
		AUDIO_SAMPLE_RATE,
		&codec_ctx.ch_layout,
		codec_ctx.sample_fmt,
		codec_ctx.sample_rate,
		0,
		null
	);
	if (ret < 0 || swresample::swr_init(swr) < 0) return NOT_FOUND~;

	long total_frames = ffmpeg_stream_frames(fmt, stream);
	log::info("Opened FFmpeg stream '%s' (rate: %d, ch: %d, frames: %d)", path, codec_ctx.sample_rate, codec_ctx.ch_layout.nb_channels, total_frames, category: log::CATEGORY_AUDIO);

	return mem::new(FfmpegDecoder, {
		.fmt_ctx = fmt,
		.codec_ctx = codec_ctx,
		.swr_ctx = swr,
		.pkt = avcodec::av_packet_alloc(),
		.frame = avutil::av_frame_alloc(),
		.stream_idx = stream_idx,
		.total_frames = total_frames
	});
}

fn long FfmpegDecoder.frame_count(&self) @dynamic => self.total_frames;

fn void FfmpegDecoder.close(&self) @dynamic
{
	avutil::av_frame_free(&self.frame);
	avcodec::av_packet_free(&self.pkt);
	swresample::swr_free(&self.swr_ctx);
	avcodec::free_context(&self.codec_ctx);
	avformat::close_input(&self.fmt_ctx);
	mem::free(self);
}

fn void FfmpegDecoder.seek(&self, long frame_target) @dynamic
{
	AVStream* stream = self.fmt_ctx.streams[self.stream_idx];
	double sec = (double)frame_target / AUDIO_SAMPLE_RATE;
	long ts = (long)(sec * stream.time_base.den / stream.time_base.num);
	avformat::av_seek_frame(self.fmt_ctx, self.stream_idx, ts, AVSEEK_FLAG_BACKWARD);
	avcodec::flush_buffers(self.codec_ctx);
	swresample::swr_init(self.swr_ctx);
	self.eof_reached = false;
}

<*
 Resamples into `out`; without `input` it drains what the resampler has buffered.

 @return "The number of frames written"
*>
fn long FfmpegDecoder.convert(&self, float* out, long max_frames, char** input = null, int input_frames = 0)
{
	char* out_bytes = (char*)out;
	int converted = swresample::swr_convert(self.swr_ctx, &out_bytes, (int)max_frames, input, input_frames);
	return math::max(converted, 0);
}

fn long FfmpegDecoder.read(&self, float* out, long frames_to_read) @dynamic
{
	long total_read = 0;

	while (true)
	{
		total_read += self.convert(out + total_read * AUDIO_CHANNELS, frames_to_read - total_read);
		if (total_read >= frames_to_read) break;

		if (avcodec::receive_frame(self.codec_ctx, self.frame) == 0)
		{
			total_read += self.convert(out + total_read * AUDIO_CHANNELS, frames_to_read - total_read, self.frame.extended_data, self.frame.nb_samples);
			avutil::av_frame_unref(self.frame);
			if (total_read >= frames_to_read) break;
			continue;
		}

		if (self.eof_reached) break;

		if (avformat::av_read_frame(self.fmt_ctx, self.pkt) < 0)
		{
			self.eof_reached = true;
			avcodec::send_packet(self.codec_ctx, null);
			continue;
		}

		if (self.pkt.stream_index == self.stream_idx)
		{
			avcodec::send_packet(self.codec_ctx, self.pkt);
		}
		avcodec::av_packet_unref(self.pkt);
	}

	return total_read;
}

// ─────────────────────────────────────────────────────────────────────────────
// Unified Audio Decoder & Prober
// ─────────────────────────────────────────────────────────────────────────────

struct AudioProbeInfo
{
	long total_frames;
	String display_name;
}

fn String? ffmpeg_get_tag(AVFormatContext* fmt, AVStream* stream, ZString key)
{
	AVDictionary*[*] sources = { fmt.metadata, stream ? stream.metadata : null };
	foreach (metadata : sources)
	{
		AVDictionaryEntry* entry = avutil::av_dict_get(metadata, key, null, 0);
		if (entry == null) continue;
		String value = entry.value.str_view().trim();
		if (value) return value;
	}
	return NOT_FOUND~;
}

fn void ffmpeg_log_metadata(String path, String source, AVDictionary* metadata)
{
	AVDictionaryEntry* entry = null;
	while ((entry = avutil::av_dict_get(metadata, "", entry, avutil::AV_DICT_IGNORE_SUFFIX)) != null)
	{
		log::info("[%s] %s tag: '%s' = '%s'", path, source, entry.key, entry.value, category: log::CATEGORY_AUDIO);
	}
}

fn String? ffmpeg_format_tags(AVFormatContext* fmt, AVStream* stream, String path)
{
	String? artist = ffmpeg_get_tag(fmt, stream, "artist") ?? ffmpeg_get_tag(fmt, stream, "album_artist");
	String? album  = ffmpeg_get_tag(fmt, stream, "album");
	String? title  = ffmpeg_get_tag(fmt, stream, "title");

	List{String} parts;
	parts.tinit();
	if (try artist) parts.push(artist);
	if (try album) parts.push(album);
	if (try title) parts.push(title);

	if (parts.is_empty()) return NOT_FOUND~;
	if (parts.len() < 3) parts.push(path.file_tbasename() ?? path);
	return string::tjoin(parts.array_view(), " - ");
}

fn AudioProbeInfo? midi_probe(String path) => @pool()
{
	TmlMessage* msgs = tml::load_filename(path.zstr_tcopy()) ?: NOT_FOUND~!;
	defer tml::free(msgs);

	long total_frames = midi_calculate_frames(msgs);
	if (total_frames == 0) return NOT_FOUND~;
	return { .total_frames = total_frames };
}

<* @param allocator : "Allocates the display name" *>
fn AudioProbeInfo? ffmpeg_probe(Allocator allocator, String path) => @pool()
{
	AVFormatContext* fmt = ffmpeg_open_context(path)!;
	defer avformat::close_input(&fmt);

	avformat::find_stream_info(fmt, null);

	int stream_idx = avformat::av_find_best_stream(fmt, AVMEDIA_TYPE_AUDIO, -1, -1, null, 0);
	AVStream* stream = (stream_idx >= 0) ? fmt.streams[stream_idx] : null;

	long total_frames = ffmpeg_stream_frames(fmt, stream);
	if (total_frames == 0)
	{
		total_frames = ffmpeg_stream_frames(fmt, null);
	}
	if (total_frames == 0) return NOT_FOUND~;

	AudioProbeInfo info;
	info.total_frames = total_frames;

	ffmpeg_log_metadata(path, "fmt", fmt.metadata);
	if (stream != null) ffmpeg_log_metadata(path, "stream", stream.metadata);

	if (try name = ffmpeg_format_tags(fmt, stream, path))
	{
		info.display_name = name.copy(allocator);
		log::info("[%s] Parsed display name: '%s'", path, name, category: log::CATEGORY_AUDIO);
	}
	else
	{
		log::info("[%s] No display tags found", path, category: log::CATEGORY_AUDIO);
	}

	return info;
}

fn AudioProbeInfo? audio_probe_file(Allocator allocator, String path) => is_midi_path(path) ? midi_probe(path) : ffmpeg_probe(allocator, path);

fn AudioDecoder? audio_decoder_open(String path)
{
	if (is_midi_path(path)) return midi_decoder_open(path)!;
	return ffmpeg_decoder_open(path)!;
}

// ─────────────────────────────────────────────────────────────────────────────
// Audio Engine & Playback State
// ─────────────────────────────────────────────────────────────────────────────

struct AudioEngine
{
	float volume;
	bool is_playing;

	AudioDecoder decoder;
	MaAudioRingBuffer rb;
	bool rb_initialized;
	Thread disk_thread;
	Mutex stream_lock;
	ConditionVariable buffer_needed;
	bool disk_thread_running;

	long requested_seek;

	long track_frames;
	long track_cursor;
	bool is_track_loaded;
	bool decoder_eof;
	bool track_eof;

	float[SCOPE_HISTORY] scope_buffer;
	uint scope_write_idx;
	uint scope_block;
	Time scope_block_time;
}

<* Drops the buffered audio and continues from `frame`. Requires `stream_lock`. *>
fn void AudioEngine.reset_position(&self, long frame)
{
	if (self.rb_initialized)
	{
		self.rb.rb.head = 0;
		self.rb.rb.tail = 0;
	}
	self.track_cursor = frame;
	self.decoder_eof = false;
	self.track_eof = false;
	self.requested_seek = -1;
}

fn void AudioEngine.pause_and_lock(&self)
{
	ma::device_stop(state.device);
	self.stream_lock.lock();
}

fn void AudioEngine.unlock_and_resume(&self)
{
	self.stream_lock.unlock();
	ma::device_start(state.device);
}

fn void AudioEngine.close_decoder(&self)
{
	if (!self.decoder) return;
	self.decoder.close();
	self.decoder = {};
}

fn void? AudioEngine.play_file(&self, String path)
{
	AudioDecoder new_decoder = audio_decoder_open(path)!;

	self.pause_and_lock();
	self.close_decoder();

	if (!self.rb_initialized)
	{
		MaAudioRingBufferConfig rb_cfg = ma::audio_ring_buffer_config_init(MA_FORMAT_F32, AUDIO_CHANNELS, AUDIO_SAMPLE_RATE, RING_BUFFER_FRAMES);
		ma::audio_ring_buffer_init(&rb_cfg, &self.rb);
		self.rb_initialized = true;
	}

	self.reset_position(0);
	self.decoder         = new_decoder;
	self.track_frames    = new_decoder.frame_count();
	self.is_track_loaded = true;
	self.is_playing      = true;

	log::info("Play '%s' (frames: %d)", path, self.track_frames, category: log::CATEGORY_AUDIO);

	self.buffer_needed.signal();
	self.unlock_and_resume();
	gfx::wake();
}

fn void AudioEngine.unload(&self)
{
	self.pause_and_lock();

	self.close_decoder();
	self.reset_position(0);
	self.track_frames    = 0;
	self.is_playing      = false;
	self.is_track_loaded = false;

	log::info("Unloaded audio", category: log::CATEGORY_AUDIO);

	self.unlock_and_resume();
}

fn void AudioEngine.toggle(&self)
{
	self.is_playing = !self.is_playing;
	log::info("Playback toggled: is_playing=%s", self.is_playing, category: log::CATEGORY_AUDIO);
	if (self.is_playing)
	{
		self.stream_lock.@in_lock() { self.buffer_needed.signal(); };
	}
	else
	{
		self.scope_buffer = {};
	}
}

fn void AudioEngine.seek_absolute(&self, long frame_target)
{
	if (!self.is_track_loaded) return;
	self.stream_lock.@in_lock()
	{
		self.requested_seek = math::min(frame_target, self.track_frames);
		self.buffer_needed.signal();
	};
	gfx::wake();
}

fn void AudioEngine.seek_relative(&self, float seconds)
{
	if (!self.is_track_loaded) return;
	log::debug("seek sec=%f cursor=%d req=%d frames=%d", seconds, self.track_cursor, self.requested_seek, self.track_frames, category: log::CATEGORY_AUDIO);
	long target = self.track_cursor + (long)(seconds * AUDIO_SAMPLE_RATE);
	self.seek_absolute(math::max(target, 0L));
}

fn void AudioEngine.capture_scope(&self, float* out, uint frame_count)
{
	for (uint frame = 0; frame < frame_count; frame++)
	{
		float left = out[frame * AUDIO_CHANNELS];
		float right = out[frame * AUDIO_CHANNELS + 1];
		self.scope_buffer[self.scope_write_idx++ % SCOPE_HISTORY] = (left + right) * 0.5f;
	}
	self.scope_block = frame_count;
	self.scope_block_time = time::now();
}

<* Follows the playback position inside the last block. *>
fn uint AudioEngine.scope_start(&self)
{
	double played = (time::now() - self.scope_block_time).to_sec() * AUDIO_SAMPLE_RATE;
	uint pending = self.scope_block - (uint)math::clamp(played, 0.0, (double)self.scope_block);
	return self.scope_write_idx - pending - SCOPE_SIZE;
}

<*
 @param pos : "Offset from start; fractions blend two samples"
*>
fn float AudioEngine.scope_sample(&self, uint start, float pos)
{
	uint i = (uint)pos;
	float a = self.scope_buffer[(start + i) % SCOPE_HISTORY];
	float b = self.scope_buffer[(start + i + 1) % SCOPE_HISTORY];
	return math::clamp(math::lerp(a, b, pos - i), -1.0f, 1.0f);
}

fn void audio_callback(MaDevice* p_device, void* p_output, void* p_input @unused, uint frame_count)
{
	AudioEngine* audio = p_device.p_user_data;
	float* out = p_output;

	if (!audio.is_playing || !audio.is_track_loaded || !audio.rb_initialized)
	{
		out[:frame_count * AUDIO_CHANNELS] = 0.0f;
		audio.capture_scope(out, frame_count);
		return;
	}

	uint total_read = 0;
	while (total_read < frame_count)
	{
		uint frames_to_read = frame_count - total_read;
		void* p_buf = null;
		uint mapped = ma::audio_ring_buffer_map_consume(&audio.rb, frames_to_read, &p_buf);
		if (mapped == 0) break;

		mem::copy(out + total_read * AUDIO_CHANNELS, p_buf, (sz)(mapped * AUDIO_FRAME_BYTES));
		ma::audio_ring_buffer_unmap_consume(&audio.rb, mapped);
		total_read += mapped;
	}

	if (!audio.decoder_eof)
	{
		audio.buffer_needed.signal();
	}
	else if (ma::ring_buffer_length(&audio.rb.rb) == 0 && !audio.track_eof && audio.requested_seek < 0)
	{
		audio.track_eof = true;
		gfx::wake();
	}

	if (audio.volume != 1.0f)
	{
		foreach (&sample : out[:total_read * AUDIO_CHANNELS]) *sample *= audio.volume;
	}

	out[total_read * AUDIO_CHANNELS : (frame_count - total_read) * AUDIO_CHANNELS] = 0.0f;

	audio.track_cursor += total_read;

	audio.capture_scope(out, frame_count);
}

const uint DISK_STREAM_CHUNK_FRAMES     = 4096;
const uint DISK_STREAM_MIN_AVAIL_FRAMES = 2048;

<*
 Applies a pending seek and decodes one chunk into the ring buffer. Requires `stream_lock`.

 @return "False if there was nothing to decode"
*>
fn bool AudioEngine.stream_chunk(&self)
{
	if (self.requested_seek >= 0 && self.decoder)
	{
		long target = self.requested_seek;
		self.decoder.seek(target);
		self.reset_position(target);
	}

	if (!self.is_track_loaded || !self.decoder || !self.rb_initialized || self.decoder_eof) return false;

	uint avail = ma::ring_buffer_capacity(&self.rb.rb) - ma::ring_buffer_length(&self.rb.rb);
	if (avail < DISK_STREAM_MIN_AVAIL_FRAMES) return false;

	uint to_write = math::min(avail, DISK_STREAM_CHUNK_FRAMES);
	void* p_buf = null;
	uint mapped = ma::audio_ring_buffer_map_produce(&self.rb, to_write, &p_buf);
	if (mapped == 0) return false;

	long frames_read = self.decoder.read(p_buf, mapped);

	if (frames_read > 0)
	{
		ma::audio_ring_buffer_unmap_produce(&self.rb, (uint)frames_read);
	}

	if (frames_read < mapped)
	{
		self.decoder_eof = true;
		return false;
	}
	return true;
}

fn int disk_stream_worker(void* arg) => @pool_init(mem, 64 * 1024)
{
	AudioEngine* audio = arg;

	audio.stream_lock.lock();
	while (audio.disk_thread_running)
	{
		if (!audio.stream_chunk()) audio.buffer_needed.wait(&audio.stream_lock);
	}
	audio.stream_lock.unlock();

	return 0;
}
