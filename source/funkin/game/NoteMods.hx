package funkin.game;

import flixel.FlxG;
import flixel.math.FlxAngle;

import funkin.backend.system.Conductor;

/**
 * Modificadores de notas estilo NotITG (`drunk`, `bumpy`, `tipsy`, `hidden`...).
 *
 * Todos los mods se aplican en `Note.draw()` sobre la transformacion de la nota
 * (posicion, angulo, escala, alpha), **no** en el shader ni en uniforms. Eso es
 * a proposito:
 *
 * - Cada nota recibe su propio valor sin uniforms por nota ni un shader por
 *   nota. El batch de OpenFL queda intacto: no se agrega ni un draw call.
 * - No cuesta GPU: es un `sin` y un par de multiplicaciones por nota visible.
 * - Funciona igual con notas sin geometria, con sustains y con notas custom.
 * - La fase del efecto depende de la distancia real de la nota al receptor, que
 *   es justo lo que hace que `drunk`/`bumpy` se vean como en NotITG.
 *
 * Los valores se pueden pedir para todas las columnas (`NoteMods.set`) o para
 * una sola (`line.mods.set`), y se pueden animar por beats con easing. Los mods
 * de una columna **se suman** a los globales.
 *
 * ```haxe
 * NoteMods.set('drunk', 40);                          // todas las columnas
 * strumLines.members[0].mods.set('drunk', 40);        // solo esa columna
 * NoteMods.tween('drunk', 0, 8, FlxEase.quadInOut);   // 8 beats hasta 0
 * NoteMods.clear();                                   // apaga todo
 * ```
 *
 * Magnitudes:
 *
 * | Mod | Unidad | 0 = | Efecto |
 * |---|---|---|---|
 * | `drunk` | pixeles | sin efecto | serpenteo horizontal |
 * | `bumpy` | pixeles | sin efecto | rebote vertical |
 * | `tipsy` | grados | sin efecto | cabeceo (rotacion) |
 * | `hidden` | 0..1 | sin efecto | las notas lejanas se apagan |
 * | `sudden` | 0..1 | sin efecto | las notas cercanas se apagan |
 * | `stealth` | 0..1 | sin efecto | 1 = invisibles |
 * | `size` | multiplicador -1.. | sin efecto | 0.5 = 1.5x, -0.5 = 0.5x |
 *
 * `waveLength`, `waveSpeed`, `tipsySpeed` y `fadeDistance` son globales y se
 * pueden tocar desde un script antes de usarlos, igual que en NotITG las
 * constantes de cada mod.
 */
class NoteMods
{
	public static inline final DRUNK = 'drunk';
	public static inline final BUMPY = 'bumpy';
	public static inline final TIPSY = 'tipsy';
	public static inline final HIDDEN = 'hidden';
	public static inline final SUDDEN = 'sudden';
	public static inline final STEALTH = 'stealth';
	public static inline final SIZE = 'size';

	/** Nombres validos, en el orden interno de `ModSet.values`. */
	public static final ALL:Array<String> = [DRUNK, BUMPY, TIPSY, HIDDEN, SUDDEN, STEALTH, SIZE];

	public static inline final COUNT:Int = 7;

	static inline final DRUNK_ID:Int = 0;
	static inline final BUMPY_ID:Int = 1;
	static inline final TIPSY_ID:Int = 2;
	static inline final HIDDEN_ID:Int = 3;
	static inline final SUDDEN_ID:Int = 4;
	static inline final STEALTH_ID:Int = 5;
	static inline final SIZE_ID:Int = 6;

	/** Mods que aplican a todas las columnas; se suman a los de cada `StrumLine`. */
	public static final global:ModSet = new ModSet();

	/** Pixels que cubre un ciclo de `drunk`/`bumpy`. */
	public static var waveLength:Float = 180.0;

	/** Velocidad de `drunk`/`bumpy`, en radianes por segundo. */
	public static var waveSpeed:Float = 2.4;

	/** Velocidad de `tipsy`, en radianes por segundo. */
	public static var tipsySpeed:Float = 1.6;

	/** Distancia al receptor (px) sobre la que `hidden`/`sudden` hacen su fade. */
	public static var fadeDistance:Float = 500.0;

	/** False hasta que algun modchart usa la API: mientras tanto no cuesta nada. */
	static var __used:Bool = false;
	static var __warned:Map<String, Bool> = [];

	public static inline function hasActive():Bool
		return __used;

	/**
	 * Marca el sistema como en uso sin tocar ningun valor: lo usa
	 * `ModchartManager` cuando un modchart declara un modificador antes de
	 * darle un porcentaje.
	 */
	public static inline function touch():Void
		__used = true;

	/**
	 * True si alguno de los mods que mueven la geometria (`drunk`, `bumpy`,
	 * `tipsy`, `size`) esta activo para esa columna. `NoteGroup` lo usa para
	 * decidir si las sustains van por la malla o por sprites normales.
	 *
	 * Los mods de alpha (`hidden`/`sudden`/`stealth`) no deforman nada, asi que
	 * no hacen falta la malla: se siguen dibujando los pedazos de siempre.
	 */
	public static function deforms(?line:StrumLine):Bool
	{
		if (!__used) return false;

		global.resolve();
		final lineMods = line != null ? line.mods : null;
		if (lineMods != null) lineMods.resolve();

		if (__deformsSet(global.values)) return true;
		return lineMods != null && __deformsSet(lineMods.values);
	}

	/**
	 * Deforma un vertice de sustain con los mods resueltos de la columna.
	 *
	 * Es una funcion **pura de la posicion del vertice**: dos pedazos que
	 * comparten un vertice lo mueven exactamente igual, por eso la malla de
	 * `SustainRibbon` no se abre en los empalmes.
	 *
	 * @param centerX Linea central del hold a la altura del vertice (para el shear de `tipsy`).
	 * @param receptorX/Y Centro del receptor.
	 */
	public static function deformVertex(?line:StrumLine, x:Float, y:Float, centerX:Float, receptorX:Float, receptorY:Float, out:Array<Float>):Void
	{
		global.resolve();
		final lineMods = line != null ? line.mods : null;
		if (lineMods != null) lineMods.resolve();

		final g = global.values;
		final l = lineMods != null ? lineMods.values : null;

		final drunk = __sum(g, l, DRUNK_ID);
		final bumpy = __sum(g, l, BUMPY_ID);
		final tipsy = __sum(g, l, TIPSY_ID);
		final size = __sum(g, l, SIZE_ID);

		final distance = Math.abs(y - receptorY);
		final t = Conductor.songPosition * 0.001;
		final length = Math.max(waveLength, 1.0);
		final wave = distance * (Math.PI * 2.0 / length);

		// tipsy: en un sprite es una rotacion; en la malla se gira el semiancho
		// de cada tramo alrededor de la linea central, asi la sustain se inclina
		// sin cortarse.
		if (tipsy != 0.0)
		{
			final theta = tipsy * Math.sin(wave + t * tipsySpeed) * FlxAngle.TO_RAD;
			final off = x - centerX;
			x = centerX + off * Math.cos(theta);
			y += off * Math.sin(theta);
		}

		// size: se escala alrededor del receptor, asi la base queda pegada a el.
		if (size != 0.0)
		{
			final factor = Math.max(0.01, 1.0 + size);
			x = receptorX + (x - receptorX) * factor;
			y = receptorY + (y - receptorY) * factor;
		}

		if (drunk != 0.0) x += drunk * Math.sin(wave + t * waveSpeed);
		if (bumpy != 0.0) y += bumpy * Math.sin(wave + t * waveSpeed);

		out[0] = x;
		out[1] = y;
	}

	/**
	 * Multiplicador de alpha de `hidden`/`sudden`/`stealth` a una distancia.
	 * La malla de sustains no tiene color por vertice (`drawTriangles` no lo
	 * soporta en flixel), asi que usa un solo alpha por linea.
	 */
	public static function alphaAt(?line:StrumLine, distance:Float):Float
	{
		global.resolve();
		final lineMods = line != null ? line.mods : null;
		if (lineMods != null) lineMods.resolve();

		final g = global.values;
		final l = lineMods != null ? lineMods.values : null;

		final hidden = __sum(g, l, HIDDEN_ID);
		final sudden = __sum(g, l, SUDDEN_ID);
		final stealth = __sum(g, l, STEALTH_ID);
		if (hidden == 0.0 && sudden == 0.0 && stealth == 0.0) return 1.0;

		// 1 = pegado al receptor, 0 = lejos.
		final near = fadeDistance <= 0.0 ? 1.0 : __clamp01(1.0 - distance / fadeDistance);
		var alphaMul = 1.0;

		if (hidden != 0.0) alphaMul *= __clamp01(1.0 - hidden * (1.0 - near));
		if (sudden != 0.0) alphaMul *= __clamp01(1.0 - sudden * near);
		if (stealth != 0.0) alphaMul *= __clamp01(1.0 - stealth);

		return alphaMul;
	}

	// ---------------------------------------------------------------- API

	/** Fija un mod para todas las columnas (o para una sola si se pasa `line`). */
	public static function set(name:String, amount:Float, ?line:StrumLine):Void
	{
		(line != null ? line.mods : global).set(name, amount);
		__used = true;
	}

	/**
	 * Anima un mod hasta `amount` en `beats` beats, con easing opcional.
	 * Reemplaza cualquier animacion anterior del mismo mod (por columna).
	 */
	public static function tween(name:String, amount:Float, beats:Float, ?ease:Float->Float, ?line:StrumLine):Void
	{
		(line != null ? line.mods : global).tween(name, amount, beats, ease);
		__used = true;
	}

	/** Valor actual del mod (los tweens ya resueltos). */
	public static function get(name:String, ?line:StrumLine):Float
		return (line != null ? line.mods : global).get(name);

	/** Apaga todos los mods (globales o de una columna) y sus animaciones. */
	public static function clear(?line:StrumLine):Void
	{
		(line != null ? line.mods : global).clear();
		__used = true;
	}

	// ---------------------------------------------------------------- aplicacion

	/**
	 * Aplica los mods a la nota. `distance` es su distancia al receptor en
	 * pixeles (la pasa `Note.draw()`); se usa como fase de la onda y para el
	 * fade de `hidden`/`sudden`.
	 *
	 * La nota se deja modificada: `Note.draw()` guarda y restaura x/y/angle/
	 * alpha/scale alrededor del dibujado.
	 */
	public static function applyTo(note:Note, distance:Float):Void
	{
		final lineMods = note.strumLine != null ? note.strumLine.mods : null;
		global.resolve();
		if (lineMods != null) lineMods.resolve();
		if (global.mask == 0 && (lineMods == null || lineMods.mask == 0)) return;

		final g = global.values;
		final l = lineMods != null ? lineMods.values : null;

		final drunk = l == null ? g[DRUNK_ID] : g[DRUNK_ID] + l[DRUNK_ID];
		final bumpy = l == null ? g[BUMPY_ID] : g[BUMPY_ID] + l[BUMPY_ID];
		final tipsy = l == null ? g[TIPSY_ID] : g[TIPSY_ID] + l[TIPSY_ID];
		final hidden = l == null ? g[HIDDEN_ID] : g[HIDDEN_ID] + l[HIDDEN_ID];
		final sudden = l == null ? g[SUDDEN_ID] : g[SUDDEN_ID] + l[SUDDEN_ID];
		final stealth = l == null ? g[STEALTH_ID] : g[STEALTH_ID] + l[STEALTH_ID];
		final size = l == null ? g[SIZE_ID] : g[SIZE_ID] + l[SIZE_ID];

		if (drunk != 0.0 || bumpy != 0.0 || tipsy != 0.0)
		{
			final t = Conductor.songPosition * 0.001;
			final length = Math.max(waveLength, 1.0);
			final wave = distance * (Math.PI * 2.0 / length);

			if (drunk != 0.0) note.x += drunk * Math.sin(wave + t * waveSpeed);
			if (bumpy != 0.0) note.y += bumpy * Math.sin(wave + t * waveSpeed);
			if (tipsy != 0.0) note.angle += tipsy * Math.sin(wave + t * tipsySpeed);
		}

		if (hidden != 0.0 || sudden != 0.0 || stealth != 0.0)
		{
			final alphaMul = alphaAt(note.strumLine, distance);
			if (alphaMul < 1.0) note.alpha *= alphaMul;
		}

		if (size != 0.0)
		{
			final factor = Math.max(0.01, 1.0 + size);
			note.scale.set(note.scale.x * factor, note.scale.y * factor);
		}
	}

	// ---------------------------------------------------------------- internos

	static inline function __clamp01(v:Float):Float
		return v < 0.0 ? 0.0 : (v > 1.0 ? 1.0 : v);

	static inline function __sum(g:Array<Float>, l:Array<Float>, index:Int):Float
		return l == null ? g[index] : g[index] + l[index];

	static inline function __deformsSet(v:Array<Float>):Bool
		return v[DRUNK_ID] != 0.0 || v[BUMPY_ID] != 0.0 || v[TIPSY_ID] != 0.0 || v[SIZE_ID] != 0.0;

	/** Indice interno del mod, o -1 si el nombre no existe (avisa una sola vez). */
	public static function id(name:String):Int
	{
		final id = ALL.indexOf(name);
		if (id < 0 && !__warned.exists(name))
		{
			__warned.set(name, true);
			FlxG.log.warn('[NoteMods] Mod desconocido: "' + name + '". Validos: ' + ALL.join(', '));
		}
		return id;
	}
}
