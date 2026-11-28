// Geometria avanzada por nota (funkin.game.NoteGeometry).
//
// Primer vertex shader del repo, asi que declara a mano los atributos/varyings
// que OpenFL y flixel esperan (mismo contrato que ShaderTemplates.vertHeaderBackCompat
// de FunkinShader.hx). El cuerpo base es el de flixel, solo que deforma la
// posicion antes de multiplicar por openfl_Matrix.
//
// Unidades: `openfl_Position` esta en pixeles del atlas/frame, asi que todos los
// desplazamientos (uOffset*, uSize, perspectiva, curva, onda) van en pixeles y
// openfl_Matrix se encarga del scale/angle/scroll de la nota.

attribute float openfl_Alpha;
attribute vec4 openfl_ColorMultiplier;
attribute vec4 openfl_ColorOffset;
attribute vec4 openfl_Position;
attribute vec2 openfl_TextureCoord;

varying float openfl_Alphav;
varying vec4 openfl_ColorMultiplierv;
varying vec4 openfl_ColorOffsetv;
varying vec2 openfl_TextureCoordv;
varying vec4 vGeometryTint;

uniform mat4 openfl_Matrix;
uniform bool openfl_HasColorTransform;

uniform vec4 uUvRect; // xy = uv de la esquina superior izquierda, zw = 1 / tamano del uv
uniform vec2 uSize;   // tamano del frame en pixeles

uniform vec2 uOffsetTL;
uniform vec2 uOffsetTR;
uniform vec2 uOffsetBL;
uniform vec2 uOffsetBR;

uniform vec4 uTintTL;
uniform vec4 uTintTR;
uniform vec4 uTintBL;
uniform vec4 uTintBR;

uniform float uPerspective;
uniform float uCurve;
uniform vec3 uWave; // x = amplitud (px), y = ciclos, z = fase (velocidad * tiempo)

void main()
{
	vec2 uv = openfl_TextureCoord;
	// 0..1 dentro del frame, sirve tanto de peso para las esquinas como de
	// coordenada para las deformaciones.
	vec2 local = clamp((uv - uUvRect.xy) * uUvRect.zw, 0.0, 1.0);

	vec2 offset = mix(mix(uOffsetTL, uOffsetTR, local.x), mix(uOffsetBL, uOffsetBR, local.x), local.y);
	vGeometryTint = mix(mix(uTintTL, uTintTR, local.x), mix(uTintBL, uTintBR, local.x), local.y);

	vec3 pos = openfl_Position.xyz;

	// Perspectiva: el ancho se escala segun la altura dentro del quad (trapecio).
	float scaleX = 1.0 + uPerspective * (local.y - 0.5);
	pos.x += (local.x - 0.5) * uSize.x * (scaleX - 1.0);

	// Curva: arquea la nota, 0 en los extremos.
	pos.x += uCurve * uSize.x * sin(3.14159265 * local.y);

	// Onda: desplaza en X segun la posicion vertical.
	pos.x += uWave.x * sin(local.y * uWave.y * 6.2831853 + uWave.z);

	pos.xy += offset;

	openfl_Alphav = openfl_Alpha;
	openfl_TextureCoordv = uv;

	if (openfl_HasColorTransform)
	{
		openfl_ColorMultiplierv = openfl_ColorMultiplier;
		openfl_ColorOffsetv = openfl_ColorOffset / 255.0;
	}

	gl_Position = openfl_Matrix * vec4(pos, openfl_Position.w);
}
