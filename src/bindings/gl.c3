module c3aud;
import std;

// Minimal OpenGL function pointers.

alias GLenum     = uint;
alias GLboolean  = char;
alias GLbitfield = uint;

const GLenum GL_COLOR_BUFFER_BIT    = 0x00004000;
const GLboolean GL_FALSE            = 0;
const GLboolean GL_TRUE             = 1;
const GLenum GL_LINES               = 0x0001;
const GLenum GL_LINE_STRIP          = 0x0003;
const GLenum GL_TRIANGLES           = 0x0004;
const GLenum GL_SRC_ALPHA           = 0x0302;
const GLenum GL_ONE_MINUS_SRC_ALPHA = 0x0303;
const GLenum GL_BLEND               = 0x0BE2;
const GLenum GL_TEXTURE_2D          = 0x0DE1;
const GLenum GL_UNSIGNED_BYTE       = 0x1401;
const GLenum GL_FLOAT               = 0x1406;
const GLenum GL_RGBA                = 0x1908;
const GLenum GL_NEAREST             = 0x2600;
const GLenum GL_LINEAR              = 0x2601;
const GLenum GL_TEXTURE_MAG_FILTER  = 0x2800;
const GLenum GL_TEXTURE_MIN_FILTER  = 0x2801;
const GLenum GL_TEXTURE0            = 0x84C0;
const GLenum GL_ARRAY_BUFFER        = 0x8892;
const GLenum GL_DYNAMIC_DRAW        = 0x88E8;
const GLenum GL_FRAGMENT_SHADER     = 0x8B30;
const GLenum GL_VERTEX_SHADER       = 0x8B31;

alias PfnVoid_Int4         = fn void(int, int, int, int);
alias PfnVoid_Enum         = fn void(GLenum);
alias PfnVoid_Float4       = fn void(float, float, float, float);
alias PfnVoid_Bitfield     = fn void(GLbitfield);
alias PfnVoid_Bool4        = fn void(GLboolean, GLboolean, GLboolean, GLboolean);
alias PfnVoid_Enum2        = fn void(GLenum, GLenum);
alias PfnVoid_Int_UintPtr  = fn void(int, uint*);
alias PfnVoid_Enum_Uint    = fn void(GLenum, uint);
alias PfnVoid_TexImage2D   = fn void(GLenum, int, int, int, int, int, GLenum, GLenum, void*);
alias PfnVoid_Enum2_Int    = fn void(GLenum, GLenum, int);
alias PfnUint_Enum         = fn uint(GLenum);
alias PfnVoid_ShaderSource = fn void(uint, int, char**, int*);
alias PfnUint_Void         = fn uint();
alias PfnVoid_Uint2        = fn void(uint, uint);
alias PfnVoid_Uint         = fn void(uint);
alias PfnInt_Uint_CharPtr  = fn int(uint, char*);
alias PfnVoid_Uniform4fv   = fn void(int, int, float*);
alias PfnVoid_BufferData   = fn void(GLenum, sz, void*, GLenum);
alias PfnVoid_VertexAttrib = fn void(uint, int, GLenum, GLboolean, int, void*);
alias PfnVoid_Enum_Int2    = fn void(GLenum, int, int);

PfnVoid_Int4         gl_viewport;
PfnVoid_Enum         gl_enable;
PfnVoid_Enum         gl_disable;
PfnVoid_Float4       gl_clear_color;
PfnVoid_Bitfield     gl_clear;
PfnVoid_Bool4        gl_color_mask;
PfnVoid_Enum2        gl_blend_func;
PfnVoid_Int_UintPtr  gl_gen_textures;
PfnVoid_Int_UintPtr  gl_delete_textures;
PfnVoid_Enum_Uint    gl_bind_texture;
PfnVoid_TexImage2D   gl_tex_image_2d;
PfnVoid_Enum2_Int    gl_tex_parameter_i;
PfnUint_Enum         gl_create_shader;
PfnVoid_ShaderSource gl_shader_source;
PfnVoid_Uint         gl_compile_shader;
PfnUint_Void         gl_create_program;
PfnVoid_Uint2        gl_attach_shader;
PfnVoid_Uint         gl_link_program;
PfnVoid_Uint         gl_delete_shader;
PfnVoid_Uint         gl_delete_program;
PfnInt_Uint_CharPtr  gl_get_uniform_location;
PfnVoid_Uint         gl_use_program;
PfnVoid_Uniform4fv   gl_uniform_4fv;
PfnVoid_Int_UintPtr  gl_gen_vertex_arrays;
PfnVoid_Int_UintPtr  gl_delete_vertex_arrays;
PfnVoid_Uint         gl_bind_vertex_array;
PfnVoid_Int_UintPtr  gl_gen_buffers;
PfnVoid_Int_UintPtr  gl_delete_buffers;
PfnVoid_Enum_Uint    gl_bind_buffer;
PfnVoid_BufferData   gl_buffer_data;
PfnVoid_Uint         gl_enable_vertex_attrib_array;
PfnVoid_VertexAttrib gl_vertex_attrib_pointer;
PfnVoid_Enum         gl_active_texture;
PfnVoid_Enum_Int2    gl_draw_arrays;

macro @gl_load(#fn_var, $name)
{
	#fn_var = gfx::get_opengl_proc($name);
}

fn void load_gl()
{
	@gl_load(gl_viewport,                   "glViewport");
	@gl_load(gl_enable,                     "glEnable");
	@gl_load(gl_disable,                    "glDisable");
	@gl_load(gl_clear_color,                "glClearColor");
	@gl_load(gl_clear,                      "glClear");
	@gl_load(gl_color_mask,                 "glColorMask");
	@gl_load(gl_blend_func,                 "glBlendFunc");
	@gl_load(gl_gen_textures,               "glGenTextures");
	@gl_load(gl_delete_textures,            "glDeleteTextures");
	@gl_load(gl_bind_texture,               "glBindTexture");
	@gl_load(gl_tex_image_2d,               "glTexImage2D");
	@gl_load(gl_tex_parameter_i,            "glTexParameteri");
	@gl_load(gl_create_shader,              "glCreateShader");
	@gl_load(gl_shader_source,              "glShaderSource");
	@gl_load(gl_compile_shader,             "glCompileShader");
	@gl_load(gl_create_program,             "glCreateProgram");
	@gl_load(gl_attach_shader,              "glAttachShader");
	@gl_load(gl_link_program,               "glLinkProgram");
	@gl_load(gl_delete_shader,              "glDeleteShader");
	@gl_load(gl_delete_program,             "glDeleteProgram");
	@gl_load(gl_get_uniform_location,       "glGetUniformLocation");
	@gl_load(gl_use_program,                "glUseProgram");
	@gl_load(gl_uniform_4fv,                "glUniform4fv");
	@gl_load(gl_gen_vertex_arrays,          "glGenVertexArrays");
	@gl_load(gl_delete_vertex_arrays,       "glDeleteVertexArrays");
	@gl_load(gl_bind_vertex_array,          "glBindVertexArray");
	@gl_load(gl_gen_buffers,                "glGenBuffers");
	@gl_load(gl_delete_buffers,             "glDeleteBuffers");
	@gl_load(gl_bind_buffer,                "glBindBuffer");
	@gl_load(gl_buffer_data,                "glBufferData");
	@gl_load(gl_enable_vertex_attrib_array, "glEnableVertexAttribArray");
	@gl_load(gl_vertex_attrib_pointer,      "glVertexAttribPointer");
	@gl_load(gl_active_texture,             "glActiveTexture");
	@gl_load(gl_draw_arrays,                "glDrawArrays");
}
