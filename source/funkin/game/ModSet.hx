package funkin.game;

import funkin.backend.system.Conductor;

/** Animacion de un mod en beats. */
typedef ModTween = {
	var index:Int;
	var from:Float;
	var to:Float;
	var start:Float;
	var duration:Float;
	@:optional var ease:Float->Float;
}

/**
 * Conjunto de mods de una columna (o de todas, en `NoteMods.global`).
 *
 * Los valores se guardan por indice (no por nombre) para que `NoteMods.applyTo`
 * los lea sin hashing por nota, pero la API publica usa los nombres de
 * `NoteMods.ALL`. `mask` dice que mods estan activos: si es 0 no hay nada que
 * aplicar y `applyTo` sale sin tocar la nota.
 *
 * Normalmente no se instancia a mano: se usa `NoteMods.set(..., line)` o
 * `strumLine.mods.set(...)`.
 */
class ModSet
{
	public var values:Array<Float>;
	public var tweens:Array<ModTween> = [];
	public var mask:Int = 0;

	var __lastPos:Float = Math.NaN;

	public function new()
	{
		values = [for (_ in 0...NoteMods.COUNT) 0.0];
	}

	/** Fija un mod (magnitud en la unidad que corresponda, ver `NoteMods`). */
	public function set(name:String, amount:Float):Void
	{
		final index = NoteMods.id(name);
		if (index < 0) return;

		__cancel(index);
		values[index] = amount;
		__lastPos = Math.NaN;
	}

	/** Anima un mod hasta `amount` en `beats` beats, con easing opcional. */
	public function tween(name:String, amount:Float, beats:Float, ?ease:Float->Float):Void
	{
		final index = NoteMods.id(name);
		if (index < 0) return;

		__cancel(index);
		tweens.push({
			index: index,
			from: values[index],
			to: amount,
			start: Conductor.curBeatFloat,
			duration: beats,
			ease: ease
		});
		__lastPos = Math.NaN;
	}

	/** Valor actual del mod, con los tweens ya resueltos. */
	public function get(name:String):Float
	{
		final index = NoteMods.id(name);
		if (index < 0) return 0.0;

		resolve();
		return values[index];
	}

	/**
	 * Resuelve los tweens y recalcula `mask`. Se cachea por `songPosition`, asi
	 * que se paga una vez por frame y no una vez por nota.
	 */
	public function resolve():Void
	{
		final pos = Conductor.songPosition;
		if (pos == __lastPos) return;
		__lastPos = pos;

		if (tweens.length > 0)
		{
			final beat = Conductor.curBeatFloat;
			var i = tweens.length - 1;

			while (i >= 0)
			{
				final tw = tweens[i];
				var t = tw.duration <= 0.0 ? 1.0 : (beat - tw.start) / tw.duration;
				if (t < 0.0) t = 0.0;
				else if (t > 1.0) t = 1.0;

				final e = tw.ease != null ? tw.ease(t) : t;
				values[tw.index] = tw.from + (tw.to - tw.from) * e;

				if (t >= 1.0) tweens.splice(i, 1);
				i--;
			}
		}

		mask = 0;
		for (i in 0...values.length)
			if (values[i] != 0.0) mask |= (1 << i);
	}

	/** Apaga todos los mods del conjunto y sus animaciones. */
	public function clear():Void
	{
		for (i in 0...values.length) values[i] = 0.0;
		tweens = [];
		mask = 0;
		__lastPos = Math.NaN;
	}

	function __cancel(index:Int):Void
	{
		var i = tweens.length - 1;
		while (i >= 0)
		{
			if (tweens[i].index == index) tweens.splice(i, 1);
			i--;
		}
	}
}
