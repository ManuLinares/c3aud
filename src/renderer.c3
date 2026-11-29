module c3aud;
import std;

struct Renderer
{
	uint flat_shader;
	int loc_flat_col;
	uint dyn_vao;
	uint dyn_vbo;

	uint font_tex;
	uint icon_tex;
	uint text_shader;
	uint text_vao;
	uint text_vbo;
	List{TextVertex} text_verts;
}

fn void Renderer.init(&self)
{
	self.flat_shader = create_shader_prog(FLAT_VS, FLAT_FS);
	self.loc_flat_col = gl_get_uniform_location(self.flat_shader, "color");

	gl_gen_vertex_arrays(1, &self.dyn_vao);
	gl_gen_buffers(1, &self.dyn_vbo);
	gl_bind_vertex_array(self.dyn_vao);
	gl_bind_buffer(GL_ARRAY_BUFFER, self.dyn_vbo);
	gl_enable_vertex_attrib_array(0);
	gl_vertex_attrib_pointer(0, 2, GL_FLOAT, GL_FALSE, (2 * float::size), null);
	gl_bind_vertex_array(0);

	init_font();
	init_icons();
}

fn void Renderer.destroy(&self)
{
	self.text_verts.free();
	gl_delete_program(self.flat_shader);
	gl_delete_program(self.text_shader);
	gl_delete_textures(1, &self.font_tex);
	gl_delete_textures(1, &self.icon_tex);
	gl_delete_vertex_arrays(1, &self.dyn_vao);
	gl_delete_buffers(1, &self.dyn_vbo);
	gl_delete_vertex_arrays(1, &self.text_vao);
	gl_delete_buffers(1, &self.text_vbo);
}

const int RGBA_BYTES = 4;

const String SHADER_PREFIX @feat(EMSCRIPTEN | WASM)   = "#version 300 es\nprecision highp float;\n";
const String SHADER_PREFIX @feat(!EMSCRIPTEN & !WASM) = "#version 330 core\n";

const ZString FLAT_VS = SHADER_PREFIX
	+++ `layout(location = 0) in vec2 vertexPosition;
void main() {
    gl_Position = vec4(vertexPosition, 0.0, 1.0);
}
`;

const ZString FLAT_FS = SHADER_PREFIX
	+++ `uniform vec4 color;
out vec4 finalColor;
void main() {
    finalColor = color;
}
`;

const ZString TEXT_VS = SHADER_PREFIX
	+++ `layout(location = 0) in vec2 vertexPosition;
layout(location = 1) in vec2 vertexTexCoord;
layout(location = 2) in vec4 vertexColor;
out vec2 fragTexCoord;
out vec4 fragColor;
void main() {
    fragTexCoord = vertexTexCoord;
    fragColor = vertexColor;
    gl_Position = vec4(vertexPosition, 0.0, 1.0);
}
`;

const ZString TEXT_FS = SHADER_PREFIX
	+++ `in vec2 fragTexCoord;
in vec4 fragColor;
uniform sampler2D fontTex;
out vec4 finalColor;
void main() {
    float a = texture(fontTex, fragTexCoord).a;
    if (a < 0.1) discard;
    finalColor = vec4(fragColor.rgb, fragColor.a * a);
}
`;

fn uint compile_shader(GLenum type, ZString source)
{
	uint shader = gl_create_shader(type);
	gl_shader_source(shader, 1, &source, null);
	gl_compile_shader(shader);
	return shader;
}

fn uint create_shader_prog(ZString vs_src, ZString fs_src)
{
	uint vs = compile_shader(GL_VERTEX_SHADER, vs_src);
	uint fs = compile_shader(GL_FRAGMENT_SHADER, fs_src);

	uint prog = gl_create_program();
	gl_attach_shader(prog, vs);
	gl_attach_shader(prog, fs);
	gl_link_program(prog);

	gl_delete_shader(vs);
	gl_delete_shader(fs);
	return prog;
}

fn uint create_texture(char[] rgba, int width, int height, int filter)
{
	uint texture;
	gl_gen_textures(1, &texture);
	gl_bind_texture(GL_TEXTURE_2D, texture);
	gl_tex_image_2d(GL_TEXTURE_2D, 0, GL_RGBA, width, height, 0, GL_RGBA, GL_UNSIGNED_BYTE, rgba.ptr);
	gl_tex_parameter_i(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, filter);
	gl_tex_parameter_i(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, filter);
	return texture;
}

fn Vec2 to_ndc(GfxSize win_sz, float x, float y) => { x / win_sz.x * 2.0f - 1.0f, 1.0f - y / win_sz.y * 2.0f };

fn void draw_rect(GfxSize win_sz, IntRect r, Color color)
{
	Vec2 p0 = to_ndc(win_sz, ...r.min());
	Vec2 p1 = to_ndc(win_sz, ...r.max());

	Vec2[*] quad = {
		p0, { p0.x, p1.y }, { p1.x, p0.y },
		{ p1.x, p0.y }, { p0.x, p1.y }, p1
	};
	draw_lines(quad[..], color, GL_TRIANGLES);
}

fn void draw_lines(Vec2[] pts, Color color, GLenum mode)
{
	gl_enable(GL_BLEND);
	gl_blend_func(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);

	gl_use_program(state.renderer.flat_shader);
	Vec4 rgba = color.rgba;
	gl_uniform_4fv(state.renderer.loc_flat_col, 1, &rgba);

	gl_bind_vertex_array(state.renderer.dyn_vao);
	gl_bind_buffer(GL_ARRAY_BUFFER, state.renderer.dyn_vbo);
	gl_buffer_data(GL_ARRAY_BUFFER, (pts.len * Vec2::size), pts.ptr, GL_DYNAMIC_DRAW);
	gl_draw_arrays(mode, 0, pts.len);
	gl_bind_vertex_array(0);
}
