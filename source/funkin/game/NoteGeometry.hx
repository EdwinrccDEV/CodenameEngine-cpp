package funkin.game;

import flixel.FlxG;

import openfl.display.ShaderParameter;

import funkin.backend.shaders.FunkinShader;
import funkin.backend.system.Conductor;

/**
 * Geometria avanzada por nota.
 *
 * Un `Note` normal se dibuja como un `FlxSprite`, y `FlxSprite` no deja tocar
 * sus vertices: solo aplica una matriz afin. Esta clase agrega eso sin salirse
 * del pipeline de flixel, con un vertex shader que deforma las 4 esquinas del
 * quad antes de proyectarlo.
 *
 * El shader es **uno solo para todas las notas** (`FunkinShader` compartido) y
 * se le cargan los uniforms justo antes de dibujar cada nota, en
 * `Note.draw()`. Crear un shader por nota serian miles de programas GL, por eso
 * no se hace.
 *
 * Uso desde un modchart:
 *
 * ```haxe
 * note.setPerspective(0.35);                                  // trapecio
 * note.setVertexOffset(NoteGeometry.CORNER_BOTTOM_RIGHT, 0, -12);
 * note.setVertexAlpha(NoteGeometry.CORNER_TOP_LEFT, 0.3);       // degradado
 * note.setWave(6, 1.5, 1);                                     // onda
 * ```
 *
 * Si el vertex shader no compila (driver, GLSL, plataforma), la primera nota
 * que lo intente lo desactiva para todas y se sigue dibujando normal: nunca
 * rompe el gameplay por esto.
 */
class NoteGeometry
{
	public static inline final CORNER_TOP_LEFT:Int = 0;
	public static inline final CORNER_TOP_RIGHT:Int = 1;
	public static inline final CORNER_BOTTOM_LEFT:Int = 2;
	public static inline final CORNER_BOTTOM_RIGHT:Int = 3;

	static inline final SHADER_PATH:String = 'engine/noteGeometry';

	/** Shader compartido; null hasta que alguna nota lo necesite. */
	static var __shader:FunkinShader = null;
	/** True si el shader fallo una vez; no se vuelve a intentar. */
	static var __unavailable:Bool = false;

	static var __uUvRect:ShaderParameter<Float> = null;
	static var __uSize:ShaderParameter<Float> = null;
	static var __uOffsetTL:ShaderParameter<Float> = null;
	static var __uOffsetTR:ShaderParameter<Float> = null;
	static var __uOffsetBL:ShaderParameter<Float> = null;
	static var __uOffsetBR:ShaderParameter<Float> = null;
	static var __uTintTL:ShaderParameter<Float> = null;
	static var __uTintTR:ShaderParameter<Float> = null;
	static var __uTintBL:ShaderParameter<Float> = null;
	static var __uTintBR:ShaderParameter<Float> = null;
	static var __uPerspective:ShaderParameter<Float> = null;
	static var __uCurve:ShaderParameter<Float> = null;
	static var __uWave:ShaderParameter<Float> = null;

	// Buffers reusados: los uniforms se asignan por referencia y OpenFL los lee
	// al dibujar, asi que no hace falta crear arrays nuevos por nota/frame.
	static final __bUvRect:Array<Float> = [0.0, 0.0, 1.0, 1.0];
	static final __bSize:Array<Float> = [1.0, 1.0];
	static final __bOffsetTL:Array<Float> = [0.0, 0.0];
	static final __bOffsetTR:Array<Float> = [0.0, 0.0];
	static final __bOffsetBL:Array<Float> = [0.0, 0.0];
	static final __bOffsetBR:Array<Float> = [0.0, 0.0];
	static final __bTintTL:Array<Float> = [1.0, 1.0, 1.0, 1.0];
	static final __bTintTR:Array<Float> = [1.0, 1.0, 1.0, 1.0];
	static final __bTintBL:Array<Float> = [1.0, 1.0, 1.0, 1.0];
	static final __bTintBR:Array<Float> = [1.0, 1.0, 1.0, 1.0];
	static final __bPerspective:Array<Float> = [0.0];
	static final __bCurve:Array<Float> = [0.0];
	static final __bWave:Array<Float> = [0.0, 0.0, 0.0];

	/** False despues de `Note.resetGeometry()`: no se toca el dibujado. */
	public var enabled:Bool = true;

	/** Desplazamiento por esquina, en pixeles del frame: `[x0, y0, x1, y1, ...]`. */
	public var offsets:Array<Float> = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];

	/** Tinte RGBA por esquina, multiplicativo: `[r0, g0, b0, a0, ...]`. */
	public var tints:Array<Float> = [
		1.0, 1.0, 1.0, 1.0,
		1.0, 1.0, 1.0, 1.0,
		1.0, 1.0, 1.0, 1.0,
		1.0, 1.0, 1.0, 1.0
	];

	/** 0 = recto, > 0 angosta la parte de arriba (trapecio). */
	public var perspective:Float = 0.0;

	/** 0 = recto, > 0 arquea la nota hacia un lado. */
	public var curve:Float = 0.0;

	/** `[amplitud px, ciclos, velocidad]`; amplitud 0 desactiva la onda. */
	public var wave:Array<Float> = [0.0, 0.0, 1.0];

	var __dirty:Bool = true;
	var __lastUvX:Float = -1.0;
	var __lastUvY:Float = -1.0;
	var __lastUvW:Float = -1.0;
	var __lastUvH:Float = -1.0;
	var __lastW:Float = -1.0;
	var __lastH:Float = -1.0;

	public function new() {}

	public static function isAvailable():Bool
	{
		return __ensureShader() != null;
	}

	/**
	 * Carga el shader compartido la primera vez y cachea los `ShaderParameter`.
	 *
	 * `hset` fuerza `__init()`, que es cuando OpenFL crea los parametros a partir
	 * del GLSL; por eso se usa aca en vez de leer `data.*` directo, que todavia
	 * estaria vacio.
	 */
	static function __ensureShader():Null<FunkinShader>
	{
		if (__unavailable) return null;
		if (__shader != null) return __shader;

		try
		{
			final shader = FunkinShader.fromFile(SHADER_PATH);

			shader.hset('uUvRect', __bUvRect);
			shader.hset('uSize', __bSize);
			shader.hset('uOffsetTL', __bOffsetTL);
			shader.hset('uOffsetTR', __bOffsetTR);
			shader.hset('uOffsetBL', __bOffsetBL);
			shader.hset('uOffsetBR', __bOffsetBR);
			shader.hset('uTintTL', __bTintTL);
			shader.hset('uTintTR', __bTintTR);
			shader.hset('uTintBL', __bTintBL);
			shader.hset('uTintBR', __bTintBR);
			shader.hset('uPerspective', 0.0);
			shader.hset('uCurve', 0.0);
			shader.hset('uWave', __bWave);

			final data = shader.data;
			__uUvRect = data.uUvRect;
			__uSize = data.uSize;
			__uOffsetTL = data.uOffsetTL;
			__uOffsetTR = data.uOffsetTR;
			__uOffsetBL = data.uOffsetBL;
			__uOffsetBR = data.uOffsetBR;
			__uTintTL = data.uTintTL;
			__uTintTR = data.uTintTR;
			__uTintBL = data.uTintBL;
			__uTintBR = data.uTintBR;
			__uPerspective = data.uPerspective;
			__uCurve = data.uCurve;
			__uWave = data.uWave;

			if (!__paramsOk())
			{
				__unavailable = true;
				FlxG.log.warn('[NoteGeometry] El shader cargo pero faltan uniforms; se desactiva.');
				return null;
			}

			__shader = shader;
		}
		catch (e:Dynamic)
		{
			__unavailable = true;
			FlxG.log.warn('[NoteGeometry] No se pudo cargar el shader de geometria: ' + Std.string(e));
			return null;
		}

		return __shader;
	}

	static inline function __paramsOk():Bool
	{
		return __uUvRect != null && __uSize != null
			&& __uOffsetTL != null && __uOffsetTR != null && __uOffsetBL != null && __uOffsetBR != null
			&& __uTintTL != null && __uTintTR != null && __uTintBL != null && __uTintBR != null
			&& __uPerspective != null && __uCurve != null && __uWave != null;
	}

	static inline function __cornerIndex(corner:Int):Int
	{
		return corner < 0 ? 0 : (corner > 3 ? 3 : corner);
	}

	/** True si el material es el de fabrica: no hace falta el shader. */
	function __isNeutral():Bool
	{
		if (perspective != 0.0 || curve != 0.0) return false;
		if (wave[0] != 0.0 && wave[1] != 0.0) return false;

		for (i in 0...offsets.length)
			if (offsets[i] != 0.0) return false;

		for (i in 0...tints.length)
			if (tints[i] != 1.0) return false;

		return true;
	}

	/** Carga los uniforms en el shader compartido y se lo asigna a la nota. */
	public function apply(note:Note):Void
	{
		if (!enabled) return;

		// Sin material propio no se toca el dibujado: la nota se dibuja igual
		// que siempre y no depende de que el shader este sano.
		if (__isNeutral())
		{
			if (note.shader == __shader) note.shader = null;
			return;
		}

		final shader = __ensureShader();
		if (shader == null)
		{
			enabled = false;
			note.shader = null;
			return;
		}

		final frame = note.frame;
		if (frame == null) return;

		final uv = frame.uv;
		final w = frame.frame != null ? frame.frame.width : note.frameWidth;
		final h = frame.frame != null ? frame.frame.height : note.frameHeight;
		if (uv == null || uv.width <= 0.0 || uv.height <= 0.0 || w <= 0.0 || h <= 0.0) return;

		if (__dirty || uv.x != __lastUvX || uv.y != __lastUvY || uv.width != __lastUvW || uv.height != __lastUvH
			|| w != __lastW || h != __lastH)
		{
			__bUvRect[0] = uv.x;
			__bUvRect[1] = uv.y;
			__bUvRect[2] = 1.0 / uv.width;
			__bUvRect[3] = 1.0 / uv.height;
			__uUvRect.value = __bUvRect;

			__bSize[0] = w;
			__bSize[1] = h;
			__uSize.value = __bSize;

			__bOffsetTL[0] = offsets[0];
			__bOffsetTL[1] = offsets[1];
			__bOffsetTR[0] = offsets[2];
			__bOffsetTR[1] = offsets[3];
			__bOffsetBL[0] = offsets[4];
			__bOffsetBL[1] = offsets[5];
			__bOffsetBR[0] = offsets[6];
			__bOffsetBR[1] = offsets[7];
			__uOffsetTL.value = __bOffsetTL;
			__uOffsetTR.value = __bOffsetTR;
			__uOffsetBL.value = __bOffsetBL;
			__uOffsetBR.value = __bOffsetBR;

			__bTintTL[0] = tints[0];
			__bTintTL[1] = tints[1];
			__bTintTL[2] = tints[2];
			__bTintTL[3] = tints[3];
			__bTintTR[0] = tints[4];
			__bTintTR[1] = tints[5];
			__bTintTR[2] = tints[6];
			__bTintTR[3] = tints[7];
			__bTintBL[0] = tints[8];
			__bTintBL[1] = tints[9];
			__bTintBL[2] = tints[10];
			__bTintBL[3] = tints[11];
			__bTintBR[0] = tints[12];
			__bTintBR[1] = tints[13];
			__bTintBR[2] = tints[14];
			__bTintBR[3] = tints[15];
			__uTintTL.value = __bTintTL;
			__uTintTR.value = __bTintTR;
			__uTintBL.value = __bTintBL;
			__uTintBR.value = __bTintBR;

			__bPerspective[0] = perspective;
			__uPerspective.value = __bPerspective;

			__bCurve[0] = curve;
			__uCurve.value = __bCurve;

			__bWave[0] = wave[0];
			__bWave[1] = wave[1];
			__bWave[2] = wave[2] * (Conductor.songPosition * 0.001);
			__uWave.value = __bWave;

			__dirty = false;
			__lastUvX = uv.x;
			__lastUvY = uv.y;
			__lastUvW = uv.width;
			__lastUvH = uv.height;
			__lastW = w;
			__lastH = h;
		}
		else if (wave[0] != 0.0 && wave[1] != 0.0)
		{
			// La onda anima aunque nada mas cambie: solo se re-sube la fase.
			__bWave[2] = wave[2] * (Conductor.songPosition * 0.001);
			__uWave.value = __bWave;
		}

		if (note.shader != shader) note.shader = shader;
	}

	public inline function setOffset(corner:Int, x:Float, y:Float):Void
	{
		final i = __cornerIndex(corner) * 2;
		offsets[i] = x;
		offsets[i + 1] = y;
		__dirty = true;
	}

	public inline function setColor(corner:Int, color:Int):Void
	{
		final i = __cornerIndex(corner) * 4;
		tints[i] = ((color >> 16) & 0xFF) / 255.0;
		tints[i + 1] = ((color >> 8) & 0xFF) / 255.0;
		tints[i + 2] = (color & 0xFF) / 255.0;
		__dirty = true;
	}

	public inline function setAlpha(corner:Int, alpha:Float):Void
	{
		tints[__cornerIndex(corner) * 4 + 3] = alpha;
		__dirty = true;
	}

	public inline function setTint(corner:Int, r:Float, g:Float, b:Float, a:Float = 1.0):Void
	{
		final i = __cornerIndex(corner) * 4;
		tints[i] = r;
		tints[i + 1] = g;
		tints[i + 2] = b;
		tints[i + 3] = a;
		__dirty = true;
	}

	public inline function setPerspective(value:Float):Void
	{
		perspective = value;
		__dirty = true;
	}

	public inline function setCurve(value:Float):Void
	{
		curve = value;
		__dirty = true;
	}

	public inline function setWave(amplitude:Float, frequency:Float, speed:Float = 1.0):Void
	{
		wave[0] = amplitude;
		wave[1] = frequency;
		wave[2] = speed;
		__dirty = true;
	}

	/** Vuelve al quad original; con el material neutro la nota deja de usar el shader. */
	public function reset():Void
	{
		for (i in 0...offsets.length) offsets[i] = 0.0;
		for (i in 0...tints.length) tints[i] = 1.0;
		perspective = 0.0;
		curve = 0.0;
		wave[0] = 0.0;
		wave[1] = 0.0;
		wave[2] = 1.0;
		__dirty = true;
	}
}
