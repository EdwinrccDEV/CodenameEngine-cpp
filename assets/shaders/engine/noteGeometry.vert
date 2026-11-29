#pragma header

// Geometria avanzada por nota (funkin.game.NoteGeometry).
//
// La pragma header de la primera linea (se expande al cargar el shader) trae
// las declaraciones de flixel: openfl_Position, openfl_Matrix,
// openfl_TextureCoord, los varyings de alpha/color y los atributos POR TILE
// (alpha, colorMultiplier, colorOffset). La pragma body dentro de main() deja
// listos openfl_Alphav, openfl_TextureCoordv y los colores.
//
// Eso es exactamente lo que faltaba antes: declarando los atributos a mano se
// ignoraba el `alpha` por tile y se usaba openfl_Alpha, que en el batch de
// quads de flixel no se alimenta; quedaba en 0 y las notas se dibujaban
// transparentes.
//
// Despues del body solo se reemplaza gl_Position, deformando la posicion del
// quad. El body ya dejo todo lo demas calculado.
//
// Unidades: `openfl_Position` esta en pixeles del frame, asi que todos los
// desplazamientos (uOffset*, uSize, perspectiva, curva, onda) van en pixeles y
// openfl_Matrix se encarga del scale/angle/scroll de la nota.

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

varying vec4 vGeometryTint;

void main(void)
{
	#pragma body

	vec2 uv = openfl_TextureCoord;
	// 0..1 dentro del frame: peso de las esquinas y coordenada de las
	// deformaciones. Es invariante al espacio del uv (normalizado o en
	// pixeles), asi que sirve con cualquier atlas.
	vec2 local = clamp((uv - uUvRect.xy) * uUvRect.zw, 0.0, 1.0);

	vec2 offset = mix(mix(uOffsetTL, uOffsetTR, local.x), mix(uOffsetBL, uOffsetBR, local.x), local.y);
	vGeometryTint = mix(mix(uTintTL, uTintTR, local.x), mix(uTintBL, uTintBR, local.x), local.y);

	vec4 pos = openfl_Position;

	// Perspectiva: el ancho se escala segun la altura dentro del quad (trapecio).
	pos.x += (local.x - 0.5) * uSize.x * uPerspective * (local.y - 0.5);

	// Curva: arquea la nota, 0 en los extremos.
	pos.x += uCurve * uSize.x * sin(3.14159265 * local.y);

	// Onda: desplaza en X segun la posicion vertical.
	pos.x += uWave.x * sin(local.y * uWave.y * 6.2831853 + uWave.z);

	pos.xy += offset;

	gl_Position = openfl_Matrix * pos;
}
