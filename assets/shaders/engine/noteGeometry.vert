#pragma header

// Geometria avanzada por nota (funkin.game.NoteGeometry).
//
// La pragma header de la primera linea (se expande al cargar el shader) trae
// las declaraciones de flixel: openfl_Position, openfl_Matrix,
// openfl_TextureCoord, los varyings de alpha/color y los atributos POR TILE
// (alpha, colorMultiplier, colorOffset). La pragma body dentro de main() deja
// listos openfl_Alphav, openfl_TextureCoordv y los colores.
//
// Eso es lo que faltaba al principio: declarando los atributos a mano se
// ignoraba el `alpha` por tile y se usaba openfl_Alpha, que en el batch de
// quads de flixel no se alimenta; quedaba en 0 y las notas se dibujaban
// transparentes.
//
// El quad se rasteriza como una HOMOGRAFIA. Una nota es un solo quad de 2
// triangulos, y cada triangulo mapea su textura de forma afin: si se mueven
// las esquinas (perspectiva, offsets) cada triangulo estira distinto y la nota
// se "dobla" por la diagonal, como si fueran dos copias pegadas. En vez de eso
// se mueven los vertices a su posicion final y se escala gl_Position por
// esquina (q = denominador de la homografia): el hardware interpola la textura
// de forma proyectiva y las aristas siguen rectas. Es el mismo truco que los
// quads 3D de CSS. Con el material neutro q = 1 y el dibujado es identico al
// de un FlxSprite normal.
//
// Unidades: `openfl_Position` esta en pixeles del frame, asi que todos los
// desplazamientos (uOffset*, uSize, perspectiva, curva, onda) van en pixeles y
// openfl_Matrix se encarga del scale/angle/scroll de la nota.
//
// Limite conocido: con 4 vertices, curva y onda se evaluan igual en las dos
// esquinas de cada lado (sin(0) == sin(2*pi*n)), asi que solo trasladan el
// quad; para que se vean como curva/onda hace falta subdividir la malla.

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

// Desplazamiento de una esquina (0..1 dentro del frame), en pixeles del frame.
vec2 cornerDelta(vec2 c)
{
	vec2 d = mix(mix(uOffsetTL, uOffsetTR, c.x), mix(uOffsetBL, uOffsetBR, c.x), c.y);
	d.x += (c.x - 0.5) * uSize.x * uPerspective * (c.y - 0.5);
	d.x += uCurve * uSize.x * sin(3.14159265 * c.y);
	d.x += uWave.x * sin(c.y * uWave.y * 6.2831853 + uWave.z);
	return d;
}

void main(void)
{
	#pragma body

	vec2 uv = openfl_TextureCoord;
	// 0..1 dentro del frame: peso de las esquinas y coordenada de las
	// deformaciones. Es invariante al espacio del uv (normalizado o en
	// pixeles), asi que sirve con cualquier atlas.
	vec2 local = clamp((uv - uUvRect.xy) * uUvRect.zw, 0.0, 1.0);

	vGeometryTint = mix(mix(uTintTL, uTintTR, local.x), mix(uTintBL, uTintBR, local.x), local.y);

	vec2 delta = cornerDelta(local);

	// Esquinas del quad ya deformadas. Solo se usan las diferencias, asi que
	// no hace falta saber donde empieza el frame dentro del atlas.
	vec2 p00 = vec2(0.0, 0.0) + cornerDelta(vec2(0.0, 0.0));
	vec2 p10 = vec2(uSize.x, 0.0) + cornerDelta(vec2(1.0, 0.0));
	vec2 p11 = vec2(uSize.x, uSize.y) + cornerDelta(vec2(1.0, 1.0));
	vec2 p01 = vec2(0.0, uSize.y) + cornerDelta(vec2(0.0, 1.0));

	// Heckbert: denominador de la homografia que lleva el rectangulo unitario
	// a esas 4 esquinas.
	float dx1 = p10.x - p11.x;
	float dx2 = p01.x - p11.x;
	float dx3 = p00.x - p10.x + p11.x - p01.x;
	float dy1 = p10.y - p11.y;
	float dy2 = p01.y - p11.y;
	float dy3 = p00.y - p10.y + p11.y - p01.y;
	float den = dx1 * dy2 - dx2 * dy1;

	float q = 1.0;
	if (abs(den) > 0.0001)
	{
		float g = (dx3 * dy2 - dx2 * dy3) / den;
		float h = (dx1 * dy3 - dx3 * dy1) / den;
		float qTL = 1.0;
		float qTR = 1.0 + g;
		float qBR = 1.0 + g + h;
		float qBL = 1.0 + h;

		// Si alguna esquina cae en (o pasa) el plano del infinito el quad no es
		// una proyeccion valida (esquinas cruzadas, offsets absurdos): mejor
		// dejarlo recto que dibujar basura. qTL es 1, asi que exigir el minimo
		// positivo descarta tambien los signos mezclados.
		if (min(min(qTL, qTR), min(qBR, qBL)) > 0.02)
			q = mix(mix(qTL, qTR, local.x), mix(qBL, qBR, local.x), local.y);
	}

	vec4 clip = openfl_Matrix * (openfl_Position + vec4(delta, 0.0, 0.0));
	gl_Position = clip * q;
}
