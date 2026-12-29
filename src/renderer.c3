module c3aud;
import std, std::hash::a5hash;

// Draw calls are recorded, then only the strips whose commands changed since the last frame are painted.

const int STRIP_H = 32;

alias Pixel = char[<4>];

enum DrawKind
{
	RECT,
	TEXT,
	ICON,
}

// Hashed as raw bytes: must not have padding.
struct DrawOp
{
	IntRect rect;
	Pixel color; // The alpha is the opacity.
	DrawKind kind;
	union
	{
		int scale;
		Icon icon;
	}
	int max_w;
}

struct DrawCmd
{
	inline DrawOp op;
	char[] glyphs;
}

struct Renderer
{
	GfxSurface surface;
	ulong[] strip_hashes;
	List{DrawCmd} cmds;
	ulong[256] font;
	char[][Icon::len] icons;
}

fn void Renderer.init(&self)
{
	self.cmds.init(mem, 1024);
	init_font();
	init_icons();
}

fn void Renderer.destroy(&self)
{
	free(self.surface.data);
	self.surface.release();
	free(self.strip_hashes);
	self.cmds.free();
	foreach (mask : self.icons) free(mask);
}

fn void? Renderer.resize(&self, GfxWindow* win, GfxSize size)
{
	if (size == self.surface.size) return;
	free(self.surface.data);
	self.surface.release();
	free(self.strip_hashes);
	self.strip_hashes = mem::new_array(ulong, ((sz)size.y + STRIP_H - 1) / STRIP_H);
	Pixel[] pixels = mem::new_array(Pixel, (sz)size.x * size.y);
	defer catch
	{
		self.surface.release();
		free(pixels);
	}
	self.surface.init(pixels.ptr, ...size, gfx::native_format(), win)!;
}

<*
 Paint what changed and send it to the window.

 @param exposed : "Area the window lost, sent even if it did not change"
*>
fn void Renderer.present(&self, GfxWindow* win, GfxRect exposed) => @pool()
{
	GfxRect bounds = { .size = self.surface.size };
	ulong[] hashes = mem::temp_array(ulong, self.strip_hashes.len);
	hashes[..] = 1; // Differs from the 0 of a strip never painted.
	foreach (&cmd : self.cmds)
	{
		IntRect? visible = cmd.rect.intersection(bounds);
		if (catch visible) continue;
		foreach (&hash : hashes[visible.y / STRIP_H..(visible.max().y - 1) / STRIP_H]) *hash = cmd.hash(*hash);
	}

	GfxRect damage = exposed;
	foreach (int i, hash : hashes)
	{
		if (hash == self.strip_hashes[i]) continue;
		self.strip_hashes[i] = hash;
		GfxRect strip = bounds.intersection({ 0, i * STRIP_H, bounds.width, STRIP_H })!!;
		self.paint(strip);
		damage = damage.is_empty() ? strip : damage.merge(strip);
	}
	self.cmds.clear();
	if (!damage.is_empty()) win.blit_surface_rect(&self.surface, damage);
}

fn void Renderer.paint(&self, IntRect clip)
{
	Pixel background = to_pixel(Color.BACKGROUND.rgba);
	foreach (row : self.view(clip)) row[..] = background;

	foreach (&cmd : self.cmds)
	{
		IntRect? visible = cmd.rect.intersection(clip);
		if (catch visible) continue;

		Pixel color = cmd.color;
		int opacity = color.a;
		color.a = background.a;
		if (cmd.kind == RECT && opacity == 255)
		{
			foreach (row : self.view(visible)) row[..] = color;
			continue;
		}
		GfxPoint offset = visible.origin - cmd.rect.origin;
		foreach (int y, row : self.view(visible))
		{
			foreach (int x, &px : row)
			{
				int alpha = opacity * self.coverage(cmd, offset.x + x, offset.y + y) / 255;
				if (alpha > 0) *px = blend(*px, color, alpha);
			}
		}
	}
}

fn Slice2d{Pixel} Renderer.view(&self, IntRect r) => { self.surface.data, self.surface.size.x, r.y, r.height, r.x, r.width };

<*
 How much of a pixel the command covers, from 0 to 255.

 @param [&in] cmd
 @param x : "Relative to the rect of the command, as is y"
*>
fn int Renderer.coverage(&self, DrawCmd* cmd, int x, int y)
{
	const int FADE_W = 40;
	switch (cmd.kind)
	{
		case RECT:
			return 255;
		case ICON:
			return self.icons[cmd.icon][y * cmd.rect.width + x];
		case TEXT:
			int col = x / cmd.scale;
			ulong glyph = self.font[cmd.glyphs[col / GLYPH_ADVANCE]];
			if (!glyph_pixel(glyph, col % GLYPH_ADVANCE, y / cmd.scale)) return 0;
			return cmd.max_w > 0 ? math::min(cmd.max_w - x, FADE_W) * 255 / FADE_W : 255;
	}
}

fn ulong DrawCmd.hash(&self, ulong seed) => a5hash::hash(self.glyphs, a5hash::hash(@as_char_view(self.op), seed));

fn Pixel blend(Pixel dst, Pixel src, int alpha) => (Pixel)(((int[<4>])src * alpha + (int[<4>])dst * (255 - alpha) + 127) / 255);

fn Pixel to_pixel(Vec4 rgba)
{
	Pixel p = (Pixel)(rgba * 255.0f + 0.5f);
	return gfx::native_format() == BGRA8 ? p.bgra : p;
}

fn void draw_rect(IntRect r, Color color)
{
	state.renderer.cmds.push({ .kind = RECT, .rect = r, .color = to_pixel(color.rgba) });
}
