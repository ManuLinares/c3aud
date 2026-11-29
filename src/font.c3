module c3aud;
import std;

struct TextVertex
{
	Vec2 pos;
	Vec2 uv;
	char[4] color;
}

fn char[4] pack_color(Vec4 c) => (char[<4>])(c.clamp({ 0, 0, 0, 0 }, { 1, 1, 1, 1 }) * 255.0f + 0.5f);

enum TextStyle : (int size, Vec4 color)
{
	BODY          { 14, { 0.85f, 0.85f, 0.85f, 1.0f } },
	TITLE         { 16, { 1.0f, 1.0f, 1.0f, 1.0f } },
	BADGE         { 12, { 1.0f, 1.0f, 1.0f, 1.0f } },
	LABEL         { 14, { 0.7f, 0.75f, 0.8f, 1.0f } },
	COUNT         { 14, { 0.45f, 0.50f, 0.55f, 1.0f } },
	TIME          { 14, { 0.8f, 0.8f, 0.8f, 1.0f } },
	DURATION      { 14, { 0.6f, 0.65f, 0.7f, 1.0f } },
	HIGHLIGHT     { 14, { 0.95f, 0.85f, 0.4f, 1.0f } },
	HINT          { 14, { 0.40f, 0.44f, 0.50f, 1.0f } },
	ERROR         { 14, { 0.85f, 0.35f, 0.35f, 1.0f } },
	TRACK_PLAYING { 14, { 0.20f, 0.90f, 0.55f, 1.0f } },
	TRACK_PAUSED  { 14, { 0.32f, 0.58f, 0.44f, 1.0f } },
}

const int GLYPH_W       = 5;
const int GLYPH_H       = 8;
const int GLYPH_ADVANCE = 6;
const int GLYPH_CELL    = 8;
const int GLYPH_FIRST   = 32;
const int GLYPH_LAST    = 255;

const int FONT_ATLAS_COLS = 16;
const int FONT_ATLAS_SIZE = FONT_ATLAS_COLS * GLYPH_CELL;

const float FONT_TEXEL = 1.0f / FONT_ATLAS_SIZE;
const float GLYPH_UV_W = GLYPH_W * FONT_TEXEL;
const float GLYPH_UV_H = GLYPH_H * FONT_TEXEL;

fn int TextStyle.scale(self) => math::max(1, self.size / GLYPH_H);
fn int text_width(String text, TextStyle style = BODY) => (int)text.utf8_codepoints() * GLYPH_ADVANCE * style.scale();

// Text wider than max_w fades out at the limit; 0 means no limit.
fn void draw_text(GfxSize win_sz, String text, int x, int y, TextStyle style, int max_w = 0)
{
	const int LINE_H = 10;
	const int FADE_W = 40;

	if (!text || win_sz.x <= 0 || win_sz.y <= 0) return;

	float scale   = style.scale();
	float advance = GLYPH_ADVANCE * scale;
	float glyph_w = GLYPH_W * scale;
	float cur_x   = x;
	float cur_y   = y;

	float inv_w = 2.0f / win_sz.x;
	float inv_h = 2.0f / win_sz.y;
	float gw = glyph_w * inv_w;
	float gh = GLYPH_H * scale * inv_h;

	float limit_x      = max_w > 0 ? cur_x + max_w : 0.0f;
	float fade_start_x = limit_x - FADE_W;

	char[4] base_col = pack_color(style.color);

	sz needed = text.len * 6;
	TextVertex[] tmp = mem::talloc_array(TextVertex, needed);
	TextVertex* v = &tmp[0];
	sz count = 0;

	StringIterator it = text.iterator();
	while (try cp = it.next())
	{
		if (cp == '\n')
		{
			cur_x = x;
			cur_y += LINE_H * scale;
			continue;
		}

		if (max_w > 0 && cur_x >= limit_x) break;

		if (cp < GLYPH_FIRST || cp > GLYPH_LAST)
		{
			cur_x += advance;
			continue;
		}

		char[4] col_left = base_col;
		char[4] col_right = base_col;

		if (max_w > 0 && (cur_x + glyph_w) > fade_start_x)
		{
			float al = math::clamp((limit_x - cur_x) / FADE_W, 0.0f, 1.0f);
			float ar = math::clamp((limit_x - (cur_x + glyph_w)) / FADE_W, 0.0f, 1.0f);

			Vec4 cl = style.color;
			cl.a *= al;
			col_left = pack_color(cl);

			Vec4 cr = style.color;
			cr.a *= ar;
			col_right = pack_color(cr);
		}

		uint idx = cp;
		uint gx  = (idx % FONT_ATLAS_COLS) * GLYPH_CELL;
		uint gy  = (idx / FONT_ATLAS_COLS) * GLYPH_CELL;

		float u0 = gx * FONT_TEXEL;
		float v0 = gy * FONT_TEXEL;
		float u1 = u0 + GLYPH_UV_W;
		float v1 = v0 + GLYPH_UV_H;

		float x0 = cur_x * inv_w - 1.0f;
		float y0 = 1.0f - cur_y * inv_h;
		float x1 = x0 + gw;
		float y1 = y0 - gh;

		v[count + 0] = { { x0, y0 }, { u0, v0 }, col_left };
		v[count + 1] = { { x0, y1 }, { u0, v1 }, col_left };
		v[count + 2] = { { x1, y0 }, { u1, v0 }, col_right };
		v[count + 3] = { { x1, y0 }, { u1, v0 }, col_right };
		v[count + 4] = { { x0, y1 }, { u0, v1 }, col_left };
		v[count + 5] = { { x1, y1 }, { u1, v1 }, col_right };
		count += 6;

		cur_x += advance;
	}

	state.renderer.text_verts.push_all(tmp[:count]);
}

fn void flush_text()
{
	draw_textured(state.renderer.font_tex, state.renderer.text_verts.array_view());
	state.renderer.text_verts.clear();
}

fn void draw_textured(uint texture, TextVertex[] verts)
{
	if (!verts) return;

	gl_enable(GL_BLEND);
	gl_blend_func(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);

	gl_use_program(state.renderer.text_shader);

	gl_active_texture(GL_TEXTURE0);
	gl_bind_texture(GL_TEXTURE_2D, texture);

	gl_bind_vertex_array(state.renderer.text_vao);
	gl_bind_buffer(GL_ARRAY_BUFFER, state.renderer.text_vbo);
	gl_buffer_data(GL_ARRAY_BUFFER, verts.len * TextVertex::size, verts.ptr, GL_DYNAMIC_DRAW);
	gl_draw_arrays(GL_TRIANGLES, 0, verts.len);
	gl_bind_vertex_array(0);

	gl_disable(GL_BLEND);
}

// ─────────────────────────────────────────────────────────────────────────────
// Embedded Font Glyphs
// ─────────────────────────────────────────────────────────────────────────────

enum FontGlyph : (char ch, ulong bitmap)
{
	A { 'A', 0b01110_10001_10001_11111_10001_10001_10001_00000UL },
	B { 'B', 0b11110_10001_10001_11110_10001_10001_11110_00000UL },
	C { 'C', 0b01111_10000_10000_10000_10000_10000_01111_00000UL },
	D { 'D', 0b11110_10001_10001_10001_10001_10001_11110_00000UL },
	E { 'E', 0b11111_10000_10000_11110_10000_10000_11111_00000UL },
	F { 'F', 0b11111_10000_10000_11110_10000_10000_10000_00000UL },
	G { 'G', 0b01111_10000_10000_10111_10001_10001_01111_00000UL },
	H { 'H', 0b10001_10001_10001_11111_10001_10001_10001_00000UL },
	I { 'I', 0b01110_00100_00100_00100_00100_00100_01110_00000UL },
	J { 'J', 0b00111_00010_00010_00010_00010_10010_01100_00000UL },
	K { 'K', 0b10001_10010_10100_11000_10100_10010_10001_00000UL },
	L { 'L', 0b10000_10000_10000_10000_10000_10000_11111_00000UL },
	M { 'M', 0b10001_11011_10101_10101_10001_10001_10001_00000UL },
	N { 'N', 0b10001_11001_10101_10011_10001_10001_10001_00000UL },
	O { 'O', 0b01110_10001_10001_10001_10001_10001_01110_00000UL },
	P { 'P', 0b11110_10001_10001_11110_10000_10000_10000_00000UL },
	Q { 'Q', 0b01110_10001_10001_10001_10101_10010_01101_00000UL },
	R { 'R', 0b11110_10001_10001_11110_10100_10010_10001_00000UL },
	S { 'S', 0b01111_10000_10000_01110_00001_00001_11110_00000UL },
	T { 'T', 0b11111_00100_00100_00100_00100_00100_00100_00000UL },
	U { 'U', 0b10001_10001_10001_10001_10001_10001_01110_00000UL },
	V { 'V', 0b10001_10001_10001_10001_10001_01010_00100_00000UL },
	W { 'W', 0b10001_10001_10001_10101_10101_11011_10001_00000UL },
	X { 'X', 0b10001_10001_01010_00100_01010_10001_10001_00000UL },
	Y { 'Y', 0b10001_10001_01010_00100_00100_00100_00100_00000UL },
	Z { 'Z', 0b11111_00001_00010_00100_01000_10000_11111_00000UL },

	LOWER_A { 'a', 0b00000_00000_01111_00001_01111_10001_01111_00000UL },
	LOWER_B { 'b', 0b10000_10000_11110_10001_10001_10001_11110_00000UL },
	LOWER_C { 'c', 0b00000_00000_01111_10000_10000_10000_01111_00000UL },
	LOWER_D { 'd', 0b00001_00001_01111_10001_10001_10001_01111_00000UL },
	LOWER_E { 'e', 0b00000_00000_01111_10001_11111_10000_01111_00000UL },
	LOWER_F { 'f', 0b00110_01001_01000_11110_01000_01000_01000_00000UL },
	LOWER_G { 'g', 0b00000_00000_01111_10001_10001_01111_00001_11110UL },
	LOWER_H { 'h', 0b10000_10000_11110_10001_10001_10001_10001_00000UL },
	LOWER_I { 'i', 0b00100_00000_01100_00100_00100_00100_01110_00000UL },
	LOWER_J { 'j', 0b00010_00000_00010_00010_00010_00010_10010_01100UL },
	LOWER_K { 'k', 0b10000_10000_10010_10100_11000_10100_10010_00000UL },
	LOWER_L { 'l', 0b01100_00100_00100_00100_00100_00100_01110_00000UL },
	LOWER_M { 'm', 0b00000_00000_11010_10101_10101_10101_10101_00000UL },
	LOWER_N { 'n', 0b00000_00000_11110_10001_10001_10001_10001_00000UL },
	LOWER_O { 'o', 0b00000_00000_01110_10001_10001_10001_01110_00000UL },
	LOWER_P { 'p', 0b00000_00000_11110_10001_10001_11110_10000_10000UL },
	LOWER_Q { 'q', 0b00000_00000_01111_10001_10001_01111_00001_00001UL },
	LOWER_R { 'r', 0b00000_00000_10110_11001_10000_10000_10000_00000UL },
	LOWER_S { 's', 0b00000_00000_01111_10000_01110_00001_11110_00000UL },
	LOWER_T { 't', 0b00100_00100_11111_00100_00100_00100_00011_00000UL },
	LOWER_U { 'u', 0b00000_00000_10001_10001_10001_10011_01101_00000UL },
	LOWER_V { 'v', 0b00000_00000_10001_10001_10001_01010_00100_00000UL },
	LOWER_W { 'w', 0b00000_00000_10001_10001_10101_10101_01010_00000UL },
	LOWER_X { 'x', 0b00000_00000_10001_01010_00100_01010_10001_00000UL },
	LOWER_Y { 'y', 0b00000_00000_10001_10001_10001_01111_00001_11110UL },
	LOWER_Z { 'z', 0b00000_00000_11111_00010_00100_01000_11111_00000UL },

	ZERO  { '0', 0b01110_10001_10011_10101_11001_10001_01110_00000UL },
	ONE   { '1', 0b00100_01100_00100_00100_00100_00100_01110_00000UL },
	TWO   { '2', 0b01110_10001_00001_00010_00100_01000_11111_00000UL },
	THREE { '3', 0b11111_00010_00100_00010_00001_10001_01110_00000UL },
	FOUR  { '4', 0b00010_00110_01010_10010_11111_00010_00010_00000UL },
	FIVE  { '5', 0b11111_10000_11110_00001_00001_10001_01110_00000UL },
	SIX   { '6', 0b00110_01000_10000_11110_10001_10001_01110_00000UL },
	SEVEN { '7', 0b11111_00001_00010_00100_01000_01000_01000_00000UL },
	EIGHT { '8', 0b01110_10001_10001_01110_10001_10001_01110_00000UL },
	NINE  { '9', 0b01110_10001_10001_01111_00001_00010_01100_00000UL },
	SPACE { ' ', 0b00000_00000_00000_00000_00000_00000_00000_00000UL },
	COLON { ':', 0b00000_00000_00110_00110_00000_00110_00110_00000UL },
	DOT   { '.', 0b00000_00000_00000_00000_00000_00110_00110_00000UL },
	PERCENT   { '%', 0b11000_11001_00010_00100_01000_10011_00011_00000UL },
	AMPERSAND { '&', 0b01100_10010_01100_01010_10001_10010_01101_00000UL },
	LBRACKET  { '[', 0b01110_01000_01000_01000_01000_01000_01110_00000UL },
	RBRACKET  { ']', 0b01110_00010_00010_00010_00010_00010_01110_00000UL },
	SLASH     { '/', 0b00001_00010_00010_00100_00100_01000_01000_10000UL },
	HYPHEN    { '-', 0b00000_00000_00000_11111_00000_00000_00000_00000UL },
	LESS      { '<', 0b00010_00100_01000_10000_01000_00100_00010_00000UL },
	GREATER   { '>', 0b01000_00100_00010_00001_00010_00100_01000_00000UL },
	PIPE      { '|', 0b00100_00100_00100_00100_00100_00100_00100_00000UL },

	UPPER_A_ACUTE     { 193, 0b00010_01110_10001_10001_11111_10001_10001_10001UL },
	UPPER_E_ACUTE     { 201, 0b00010_11111_10000_10000_11110_10000_10000_11111UL },
	UPPER_I_ACUTE     { 205, 0b00010_01110_00100_00100_00100_00100_00100_01110UL },
	UPPER_N_TILDE     { 209, 0b01100_10001_11001_10101_10011_10001_10001_10001UL },
	UPPER_O_ACUTE     { 211, 0b00010_01110_10001_10001_10001_10001_10001_01110UL },
	UPPER_U_ACUTE     { 218, 0b00010_10001_10001_10001_10001_10001_10001_01110UL },
	UPPER_U_DIERESIS  { 220, 0b01010_10001_10001_10001_10001_10001_10001_01110UL },

	LOWER_A_ACUTE     { 225, 0b00010_00100_01111_00001_01111_10001_01111_00000UL },
	LOWER_E_ACUTE     { 233, 0b00010_00100_01111_10001_11111_10000_01111_00000UL },
	LOWER_I_ACUTE     { 237, 0b00010_00100_01100_00100_00100_00100_01110_00000UL },
	LOWER_N_TILDE     { 241, 0b01100_00110_11110_10001_10001_10001_10001_00000UL },
	LOWER_O_ACUTE     { 243, 0b00010_00100_01110_10001_10001_10001_01110_00000UL },
	LOWER_U_ACUTE     { 250, 0b00010_00100_10001_10001_10001_10011_01101_00000UL },
	LOWER_U_DIERESIS  { 252, 0b00000_01010_10001_10001_10001_10011_01101_00000UL },

	INVERTED_EXCLAM   { 161, 0b00000_00100_00000_00100_00100_00100_00100_00000UL },
	INVERTED_QUESTION { 191, 0b00000_00100_00000_00100_00010_10001_01110_00000UL },
}

fn void init_font()
{
	char[] atlas = mem::new_array(char, FONT_ATLAS_SIZE * FONT_ATLAS_SIZE * RGBA_BYTES);
	defer free(atlas);

	foreach (g : FontGlyph::values)
	{
		int i = g.ch;
		ulong bits = g.bitmap;
		int gx = (i % FONT_ATLAS_COLS) * GLYPH_CELL;
		int gy = (i / FONT_ATLAS_COLS) * GLYPH_CELL;
		for (int r = 0; r < GLYPH_H; r++)
		{
			for (int c = 0; c < GLYPH_W; c++)
			{
				if (((bits >> (GLYPH_W * GLYPH_H - 1 - (r * GLYPH_W + c))) & 1) != 0)
				{
					int p = ((gy + r) * FONT_ATLAS_SIZE + (gx + c)) * RGBA_BYTES;
					atlas[p..p + 3] = 255;
				}
			}
		}
	}

	state.renderer.font_tex = create_texture(atlas, FONT_ATLAS_SIZE, FONT_ATLAS_SIZE, GL_NEAREST);
	state.renderer.text_shader = create_shader_prog(TEXT_VS, TEXT_FS);

	gl_gen_vertex_arrays(1, &state.renderer.text_vao);
	gl_gen_buffers(1, &state.renderer.text_vbo);
	gl_bind_vertex_array(state.renderer.text_vao);
	gl_bind_buffer(GL_ARRAY_BUFFER, state.renderer.text_vbo);
	gl_enable_vertex_attrib_array(0);
	gl_vertex_attrib_pointer(0, 2, GL_FLOAT, GL_FALSE, TextVertex::size, null);
	gl_enable_vertex_attrib_array(1);
	gl_vertex_attrib_pointer(1, 2, GL_FLOAT, GL_FALSE, TextVertex::size, (void*)(2 * float::size));
	gl_enable_vertex_attrib_array(2);
	gl_vertex_attrib_pointer(2, 4, GL_UNSIGNED_BYTE, GL_TRUE, TextVertex::size, (void*)(4 * float::size));
	gl_bind_vertex_array(0);

	state.renderer.text_verts.init(mem, 8192);
}
