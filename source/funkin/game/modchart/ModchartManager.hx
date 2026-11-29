package funkin.game.modchart;

import flixel.FlxG;

import funkin.backend.system.Conductor;
import funkin.game.ModSet;
import funkin.game.NoteMods;
import funkin.game.PlayState;

/** Un evento de la linea de tiempo (todo en beats). */
typedef ModchartEvent = {
	/** Beat en el que se dispara. */
	var beat:Float;
	/** Uno de los `ModchartManager.KIND_*`. */
	var kind:Int;
	/** Modificador afectado (null en callbacks). */
	var mod:String;
	var value:Float;
	/** Duracion del tween, en beats. */
	var length:Float;
	/** Easing (`FlxEase.*`); null = lineal. */
	var ease:Float->Float;
	/** Columna/player al que aplica; -1 = todos. */
	var player:Int;
	/** Playfield al que aplica; -1 / 0 = el unico que hay. */
	var field:Int;
	/** Callback (solo `callback` / `repeater`). */
	var func:Void->Void;
	/** Proximo beat del `repeater`. */
	var next:Float;
}

/**
 * Capa de compatibilidad con la API de **FunkinModchart**
 * (dotaxel/FunkinModchart, Apache-2.0) montada sobre `NoteMods` / `ModSet`.
 *
 * Del proyecto original se toma **la API y el modelo de tiempo** (manager con
 * porcentajes por modificador y una linea de eventos por beat), no el dibujado:
 * el repo esta archivado y su propio README lista camaras mal resueltas,
 * propiedades de `FlxSprite`/`FlxFrame` mal implementadas en los renderers y
 * caidas de frames. Aca el render sigue siendo el nuestro (`NoteMods.applyTo`,
 * `NoteGeometry` y la malla de `SustainRibbon`), que es justo la parte que
 * mantiene las sustains conectadas.
 *
 * Las firmas copian las de `modchart.Manager` tal como estan en el codigo (el
 * `DOC.md` del repo esta desactualizado: por ejemplo `setPercent` lleva
 * `player` antes que `field`).
 *
 * ```haxe
 * final mc = ModchartManager.instance;
 * mc.addModifier('drunk');
 * mc.setPercent('drunk', 40);                          // todas las columnas
 * mc.setPercent('drunk', 40, 0);                       // solo el player 0
 * mc.set('drunk', 4, 40);                              // de golpe en el beat 4
 * mc.ease('drunk', 8, 4, 0, FlxEase.quadOut);          // del 8 al 12, hasta 0
 * mc.setAdd('bumpy', 12, 20);                          // suma 20 en el beat 12
 * mc.callback(16, () -> NoteMods.clear());
 * mc.repeater(16, 8, () -> FlxG.camera.shake(0.01, 0.05)); // una vez por beat
 * ```
 *
 * Diferencias a proposito:
 *
 * - `callback` / `repeater` reciben `Void->Void`: FM pasa un `Event` que aca no
 *   existe porque no hay pipeline de eventos propio.
 * - `addPlayfield` cuenta el playfield, pero los mods siguen siendo globales:
 *   playfields reales necesitan dibujar las notas varias veces. `field` se
 *   acepta y se ignora con un aviso.
 * - `addScriptedModifier` / `node` no estan: los modificadores custom necesitan
 *   un hook de aplicacion por nota, que todavia no existe.
 */
class ModchartManager
{
	/** Instancia unica, igual que `modchart.Manager.instance`. */
	public static var instance(default, null):ModchartManager = new ModchartManager();

	static inline final KIND_SET:Int = 0;
	static inline final KIND_EASE:Int = 1;
	static inline final KIND_ADD:Int = 2;
	static inline final KIND_SET_ADD:Int = 3;
	static inline final KIND_CALLBACK:Int = 4;
	static inline final KIND_REPEATER:Int = 5;

	/** Eventos pendientes, ordenados por beat de menor a mayor. */
	var __events:Array<ModchartEvent> = [];

	/** Alias de modificadores (`alias(nombre, alias)`). */
	var __aliases:Map<String, String> = [];

	/** Playfields pedidos por el modchart (todavia no se renderizan aparte). */
	public var playfieldCount(default, null):Int = 1;

	var __warned:Map<String, Bool> = [];

	public function new() {}

	// --------------------------------------------------------------- mods

	/** Declara un modificador. En FM lo instancia; aca solo valida el nombre. */
	public function addModifier(name:String, field:Int = -1):Void
	{
		__checkField(field);
		if (NoteMods.id(__name(name)) < 0) return;
		NoteMods.touch();
	}

	/** Fija el porcentaje de un modificador. `player` -1 = todas las columnas. */
	public function setPercent(name:String, value:Float, player:Int = -1, field:Int = -1):Void
	{
		__checkField(field);
		__modsFor(player).set(__name(name), value);
		NoteMods.touch();
	}

	/** Porcentaje actual del modificador (con los tweens ya resueltos). */
	public function getPercent(name:String, player:Int = -1, field:Int = -1):Float
	{
		__checkField(field);
		return __modsFor(player).get(__name(name));
	}

	/** Alias de un modificador (nombres de NotITG u otros motores). */
	public function alias(name:String, aliasName:String, field:Int = -1):Void
	{
		__checkField(field);
		__aliases.set(aliasName, name);
		NoteMods.touch();
	}

	// ------------------------------------------------------------- tiempo

	/** Fija el valor de golpe en el beat indicado. */
	public function set(name:String, beat:Float, value:Float, player:Int = -1, field:Int = -1):Void
	{
		final e = __event(beat, KIND_SET);
		e.mod = name;
		e.value = value;
		e.player = player;
		e.field = field;
		__push(e);
	}

	/** Anima hasta `value` en `length` beats, empezando en `beat`. */
	public function ease(name:String, beat:Float, length:Float, value:Float = 1.0, ?easeFunc:Float->Float, player:Int = -1, field:Int = -1):Void
	{
		final e = __event(beat, KIND_EASE);
		e.mod = name;
		e.value = value;
		e.length = length;
		e.ease = easeFunc;
		e.player = player;
		e.field = field;
		__push(e);
	}

	/** Suma `value` al valor actual, animando en `length` beats. */
	public function add(name:String, beat:Float, length:Float, value:Float = 1.0, ?easeFunc:Float->Float, player:Int = -1, field:Int = -1):Void
	{
		final e = __event(beat, KIND_ADD);
		e.mod = name;
		e.value = value;
		e.length = length;
		e.ease = easeFunc;
		e.player = player;
		e.field = field;
		__push(e);
	}

	/** Suma `value` al valor actual, de golpe. */
	public function setAdd(name:String, beat:Float, value:Float, player:Int = -1, field:Int = -1):Void
	{
		final e = __event(beat, KIND_SET_ADD);
		e.mod = name;
		e.value = value;
		e.player = player;
		e.field = field;
		__push(e);
	}

	/** Ejecuta `func` al llegar a `beat`. */
	public function callback(beat:Float, func:Void->Void, field:Int = -1):Void
	{
		final e = __event(beat, KIND_CALLBACK);
		e.func = func;
		e.field = field;
		__push(e);
	}

	/**
	 * Ejecuta `func` una vez por beat, desde `beat` hasta `beat + length`.
	 * (FM lo usa para pulsos: un beat es la division mas util para eso.)
	 */
	public function repeater(beat:Float, length:Float, func:Void->Void, field:Int = -1):Void
	{
		final e = __event(beat, KIND_REPEATER);
		e.func = func;
		e.length = length;
		e.next = beat;
		e.field = field;
		__push(e);
	}

	/** Crea otro playfield. Por ahora comparten mods (ver el comentario de la clase). */
	public function addPlayfield():Int
	{
		if (playfieldCount == 1 && !__warned.exists('playfield'))
		{
			__warned.set('playfield', true);
			FlxG.log.warn('[Modchart] addPlayfield: por ahora los playfields comparten los mods del juego');
		}
		return playfieldCount++;
	}

	/**
	 * Procesa los eventos cuyo beat ya llego. Lo llama `PlayState.update()`.
	 * Sin eventos no hace nada: una cancion sin modchart no paga nada.
	 */
	public function update():Void
	{
		final total = __events.length;
		if (total == 0) return;

		final beat = Conductor.curBeatFloat;
		var write = 0;

		for (read in 0...total)
		{
			final e = __events[read];

			if (e.beat > beat)
			{
				__events[write++] = e;
				continue;
			}

			if (e.kind == KIND_REPEATER)
			{
				final end = e.beat + e.length;
				var guard = 0;
				while (e.next <= beat && e.next <= end && guard++ < 64)
				{
					if (e.func != null) e.func();
					e.next += 1.0;
				}
				if (beat < end) __events[write++] = e;
				continue;
			}

			if (e.kind == KIND_CALLBACK)
			{
				if (e.func != null) e.func();
				continue;
			}

			__apply(e);
		}

		if (write != total) __events.resize(write);
	}

	/** Borra la linea de tiempo y apaga los mods globales (inicio de cancion). */
	public function reset():Void
	{
		__events.resize(0);
		__aliases.clear();
		__warned.clear();
		playfieldCount = 1;
		// Solo el conjunto global: asi una cancion sin modchart no marca el
		// sistema como "en uso" y las notas no pagan nada en `Note.draw()`.
		NoteMods.global.clear();
	}

	// ------------------------------------------------------------ internos

	function __apply(e:ModchartEvent):Void
	{
		final mods = __modsFor(e.player);
		final name = __name(e.mod);

		if (e.kind == KIND_SET) mods.set(name, e.value);
		else if (e.kind == KIND_EASE) mods.tween(name, e.value, e.length, e.ease);
		else if (e.kind == KIND_ADD) mods.tween(name, mods.get(name) + e.value, e.length, e.ease);
		else if (e.kind == KIND_SET_ADD) mods.set(name, mods.get(name) + e.value);

		NoteMods.touch();
	}

	/** Insercion ordenada: la linea de tiempo se recorre de menor a mayor. */
	function __push(event:ModchartEvent):Void
	{
		var i = __events.length;
		while (i > 0 && __events[i - 1].beat > event.beat) i--;
		__events.insert(i, event);
	}

	function __event(beat:Float, kind:Int):ModchartEvent
		return {
			beat: beat,
			kind: kind,
			mod: null,
			value: 0.0,
			length: 0.0,
			ease: null,
			player: -1,
			field: -1,
			func: null,
			next: 0.0
		};

	/** Conjunto de mods de una columna, o el global si `player` es -1. */
	function __modsFor(player:Int):ModSet
	{
		if (player < 0) return NoteMods.global;

		final state = PlayState.instance;
		if (state == null || state.strumLines == null) return NoteMods.global;

		final line = state.strumLines.members[player];
		return line != null && line.mods != null ? line.mods : NoteMods.global;
	}

	inline function __name(name:String):String
	{
		if (name == null) return null;
		final target = __aliases.get(name);
		return target != null ? target : name;
	}

	function __checkField(field:Int):Void
	{
		if (field <= 0) return;
		final key = 'field' + field;
		if (__warned.exists(key)) return;

		__warned.set(key, true);
		FlxG.log.warn('[Modchart] field ' + field + ': todavia no hay playfields separados, se aplica a todo');
	}
}
