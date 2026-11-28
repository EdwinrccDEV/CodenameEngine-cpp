#pragma header

// Geometria avanzada por nota (funkin.game.NoteGeometry).
//
// flixel_texture2D ya aplica el color transform y el alpha del sprite, asi que
// aca solo se multiplica el tinte interpolado que manda el vertex shader.
// El alpha del tinte tambien escala el RGB para que un fade por vertice no
// deje el borde brillante.

varying vec4 vGeometryTint;

void main()
{
	vec4 color = flixel_texture2D(bitmap, openfl_TextureCoordv);
	vec4 tint = vGeometryTint;

	gl_FragColor = vec4(color.rgb * tint.rgb * tint.a, color.a * tint.a);
}
