package funkin.game;

import flixel.FlxG;
import flixel.FlxCamera;
import flixel.FlxStrip;
import flixel.graphics.FlxGraphic;
import flixel.graphics.frames.FlxFrame;
import flixel.graphics.tile.FlxDrawTrianglesItem.DrawData;

import funkin.backend.system.Conductor;

/**
 * Malla (cinta) de sustains de una `StrumLine`.
 *
 * Una sustain normal son decenas de `Note` sueltas, y cada una se dibuja como
 * su propio sprite: cuando un mod mueve, rota o escala cada pedazo, los
 * empalmes se abren y la sustain queda como una cadena de bloques.
 *
 * Aca se dibujan todos los pedazos de una linea como **una sola malla**, en un
 * solo `drawTriangles`:
 *
 * - Los vertices de un pedazo y del siguiente caen en el mismo lugar antes de
 *   los mods, y el mod es una funcion pura de la posicion del vertice (su
 *   distancia al receptor). Dos pedazos que comparten un vertice lo mueven
 *   exactamente igual: no hay huecos, la sustain se estira como en NotITG.
 * - Los pedazos se subdividen antes de deformarlos, asi que una sustain se
 *   curva suave en vez de quedar partida en tramos rectos.
 * - Cuesta un draw call por atlas y por linea, no uno por pedazo.
 *
 * Sin mods de deformacion no se usa nada de esto: `NoteGroup` sigue dibujando
 * los sprites de siempre (`NoteMods.deforms` lo decide), asi que una cancion
 * sin modchart no paga absolutamente nada.
 */
class SustainRibbon
{
	/**
	 * Alto en pixeles de cada tramo de la malla. Mas chico = curva mas suave.
	 *
	 * Cada tramo es recto: la deformacion se evalua en sus dos extremos y se
	 * interpola en linea recta. Con `drunk`/`tipsy` grandes hace falta que el
	 * tramo sea corto respecto de la onda (`NoteMods.waveLength`, 180px), o la
	 * sustain se ve como una cadena de bloques. 6px da ~30 muestras por ciclo.
	 */
	public static var step:Float = 6.0;

	/** Tramos maximos por pedazo de sustain (tope de vertices: 4 por tramo). */
	public static inline final MAX_SLICES:Int = 48;

	/**
	 * Interruptor de la malla. Apagado, las sustains vuelven a dibujarse como
	 * sprites de siempre (util para comparar desde un modchart:
	 * `SustainRibbon.enabled = false;`).
	 */
	public static var enabled:Bool = true;

	var strips:Array<RibbonStrip> = [];
	var __pieces:Int = 0;
	/** Avisos ya emitidos, por motivo: un motivo nuevo si se reporta. */
	static var __warned:Map<String, Bool> = [];

	public function new() {}

	/** Empieza un frame: vacia la malla de todos los atlas. */
	public function begin():Void
	{
		__pieces = 0;
		for (s in strips)
			s.begin();
	}

	/**
	 * Agrega un pedazo de sustain a la malla.
	 * @return false si el pedazo no se pudo meter (sin atlas, sin strum, frame
	 *         invalido o tamano cero): el que llama lo dibuja como sprite
	 *         normal, asi una sustain nunca desaparece por un fallo de la malla.
	 *         Un pedazo ya consumido por el hold vuelve `true` (esta manejado:
	 *         no hay nada que dibujar).
	 */
	public function addPiece(note:Note):Bool
	{
		// Nota que su `Strum` todavia no posiciono: no es un fallo de la malla y
		// no vale la pena avisar. Se dibuja como sprite como cualquier nota.
		if (note.graphic == null || note.__strum == null) return false;

		final strip = __getStrip(note.graphic);
		if (!strip.addPiece(note))
		{
			// Pedazo que ya se consumio entero (esta dentro del radio de `eat` del
			// hold): no hay nada que dibujar y **no** es un fallo. Dibujarlo como
			// sprite lo devolveria a la pantalla entero y con los mods aplicados
			// pieza por pieza, que es justo la cadena de bloques con huecos que
			// pasa al mantener una sustain con `drunk`/`tipsy`.
			if (strip.lastEaten) return true;

			// Un motivo nuevo por aviso: si la malla no acepta un pedazo, saber
			// por que en vez de que las sustains simplemente no aparezcan.
			final reason = strip.lastError;
			if (!__warned.exists(reason))
			{
				__warned.set(reason, true);
				FlxG.log.warn('[SustainRibbon] sustain sin malla (' + reason + '): se dibuja como sprite');
			}
			return false;
		}

		__pieces++;
		return true;
	}

	/** Dibuja la malla completa (una pasada por camara y atlas). */
	public function draw(?cameras:Array<FlxCamera>):Void
	{
		if (__pieces == 0) return;

		for (s in strips)
			s.drawStrip(cameras);
	}

	public function destroy():Void
	{
		for (s in strips)
			s.destroy();
		strips = [];
	}

	function __getStrip(graphic:FlxGraphic):RibbonStrip
	{
		for (s in strips)
			if (s.graphic == graphic) return s;

		final strip = new RibbonStrip();
		strip.graphic = graphic;
		strips.push(strip);
		return strip;
	}
}

/**
 * Una `FlxStrip` por atlas.
 *
 * Los vertices se guardan en coordenadas de dibujo (las mismas que usan las
 * notas antes de la camara) y **al dibujar** se les resta el scroll de cada
 * camara con el `scrollFactor` de su propio pedazo. Asi no hay un
 * `scrollFactor` unico para la tira (cada pedazo puede tener otro) y la unica
 * culling que hace flixel para triangulos -un solo rectangulo por tira- se
 * calcula sobre las coordenadas reales de pantalla.
 *
 * En downscroll la camara HUD espeja la Y de cada sprite
 * (`HudCamera.alterScreenPosition`); la malla hace el mismo espejo o las
 * sustains terminan al lado contrario de sus notas.
 */
class RibbonStrip extends FlxStrip
{
	var __quads:Int = 0;

	/** Motivo del ultimo pedazo rechazado (solo para el aviso de depuracion). */
	public var lastError:String = '';

	/** True si el ultimo pedazo no aporto geometria por estar ya consumido. */
	public var lastEaten:Bool = false;

	/** `scrollFactor` de cada vertice (x,y intercalados), en el orden de `vertices`. */
	var __sf:Array<Float> = [];

	/**
	 * Centro en Y de cada quad, ya deformado, en el orden de `vertices`.
	 * Se usa para espejar la malla en downscroll sin dar vuelta su contenido.
	 */
	var __quadY:Array<Float> = [];

	/** Buffer reusado con los vertices en espacio de pantalla, por camara. */
	var __screen:DrawData<Float> = new DrawData<Float>();

	// Buffers reusados: no se asigna ni un array por frame.
	var __quad:Array<Float> = [0.0, 0.0, 0.0, 0.0, 0.0];
	var __def:Array<Float> = [0.0, 0.0];

	public function new()
	{
		super();
		antialiasing = true;
		// La tira vive en el origen: los vertices ya traen la posicion final.
		x = 0.0;
		y = 0.0;
		scrollFactor.set(0, 0);
		offset.set(0, 0);
		// `addPiece` sube el alpha al maximo de los pedazos (ver `begin`).
		alpha = 0;
		colorTransform.alphaMultiplier = 0;
	}

	public function begin():Void
	{
		__quads = 0;
		vertices.length = 0;
		indices.length = 0;
		uvtData.length = 0;
		__sf.splice(0, __sf.length);
		__quadY.splice(0, __quadY.length);
		// Vuelve a 0 para que `addPiece` tome el alpha **maximo** de la tira.
		alpha = 0;
		colorTransform.alphaMultiplier = 0;
	}

	/**
	 * @return false si el pedazo no aporto geometria (frame nulo, tamano cero
	 *         o coordenadas no finitas): el que llama lo dibuja como sprite.
	 */
	public function addPiece(note:Note):Bool
	{
		// Estado del pedazo anterior fuera: si no, un pedazo ya consumido se
		// reportaria con el motivo viejo y se dibujaria como sprite.
		lastError = '';
		lastEaten = false;

		// Frame **sin** recortar: el pedazo ya comido se corta mas abajo por
		// geometria (`eat`); si se usara el frame recortado por `clipRect` el
		// uv vendria cortado y el corte se aplicaria dos veces.
		final frameIndex = note.animation != null ? note.animation.frameIndex : -1;
		var frame:FlxFrame = null;
		if (note.frames != null && frameIndex >= 0 && frameIndex < note.frames.frames.length)
			frame = note.frames.frames[frameIndex];
		if (frame == null) frame = note.frame; // ultimo recurso: el frame actual
		if (frame == null)
		{
			lastError = 'frame nulo';
			return false;
		}

		// Quad del pedazo tal como lo dibujaria `Note.draw()` sin mods.
		note.__getDrawQuad(__quad);
		final cx = __quad[0], cy = __quad[1];
		var hw = __quad[2], hh = __quad[3];
		final angle = __quad[4];
		if (!__finite(cx) || !__finite(cy) || !__finite(hw) || !__finite(hh) || !__finite(angle))
		{
			lastError = 'quad no finito (c=' + cx + ',' + cy + ', tam=' + hw + 'x' + hh + ', ang=' + angle + ')';
			return false;
		}
		if (hw == 0.0 || hh == 0.0)
		{
			lastError = 'tamano cero (scale=' + note.scale.x + 'x' + note.scale.y + ')';
			return false;
		}

		// `flipX`/`flipY` en flixel espejan el quad; aca se espeja igual para
		// que el uv siga apuntando a la misma esquina del frame.
		if (note.flipX) hw = -hw;
		if (note.flipY) hh = -hh;

		final strum = note.__strum;
		final receptorX = strum.x + strum.width * 0.5;
		final receptorY = strum.y + strum.height * 0.5;
		final line = note.strumLine;
		final sfX = note.scrollFactor.x;
		final sfY = note.scrollFactor.y;

		if (__quads == 0)
		{
			// Propiedades comunes a la linea; el alpha es uno solo para toda la
			// malla porque drawTriangles no tiene color por vertice.
			blend = note.blend;
			antialiasing = note.antialiasing;
		}

		// El alpha de la tira es el **maximo** de sus pedazos: si se tomara el
		// del primero, un solo pedazo ya consumido (alpha 0) apagaria todas las
		// sustains de la linea.
		final a = note.alpha * NoteMods.alphaAt(line, Math.abs(cy - receptorY));
		if (a > alpha)
		{
			alpha = a;
			colorTransform.alphaMultiplier = a;
		}

		// Parte ya consumida del hold, medida desde el receptor (px).
		var eat = 0.0;
		final head = note.sustainParent;
		if (head != null && head.wasGoodHit && !head.noSustainClip)
		{
			final speed = strum.getScrollSpeed(note);
			eat = (Conductor.songPosition - head.strumTime) * 0.45 * Math.abs(speed);
			if (!(eat > 0.0)) eat = 0.0;
		}

		final c = Math.cos(angle), s = Math.sin(angle);
		// Extremos de la linea central del pedazo y semiancho ya rotados.
		final topX = cx + s * hh, topY = cy - c * hh;
		final botX = cx - s * hh, botY = cy + c * hh;
		final rightX = c * hw, rightY = s * hw;

		final stepSize = SustainRibbon.step > 1.0 ? SustainRibbon.step : 1.0;
		var slices = Std.int(Math.ceil((Math.abs(hh) * 2.0) / stepSize));
		if (slices < 1) slices = 1;
		else if (slices > SustainRibbon.MAX_SLICES) slices = SustainRibbon.MAX_SLICES;

		// Ojo: `FlxUVRect` reusa los campos de `FlxRect` pero guarda **bordes**:
		// `x` = izquierda, `width` = derecha, `y` = arriba, `height` = abajo.
		// (no es origen + tamano, como en un `FlxRect` normal)
		final uv = frame.uv;
		if (uv == null)
		{
			lastError = 'uv nulo';
			return false;
		}
		final u0 = uv.x, u1 = uv.width;
		final v0 = uv.y, v1 = uv.height;

		var added = 0;

		for (j in 0...slices)
		{
			var t0 = j / slices;
			var t1 = (j + 1) / slices;

			// El hold se consume desde el extremo pegado al receptor: se corta
			// en la altura donde la distancia al receptor es `eat`.
			final d0 = Math.abs((topY + (botY - topY) * t0) - receptorY);
			final d1 = Math.abs((topY + (botY - topY) * t1) - receptorY);

			if (d0 <= eat && d1 <= eat) continue;
			if (d0 < eat && d1 != d0) t0 += (t1 - t0) * ((eat - d0) / (d1 - d0));
			else if (d1 < eat && d1 != d0) t1 += (t0 - t1) * ((eat - d1) / (d0 - d1));

			final centerX0 = topX + (botX - topX) * t0;
			final centerY0 = topY + (botY - topY) * t0;
			final centerX1 = topX + (botX - topX) * t1;
			final centerY1 = topY + (botY - topY) * t1;

			// Los 4 vertices se deforman **antes** de empujar nada: si uno sale
			// mal, el quad entero se descarta y `vertices`/`uvtData` no se
			// desincronizan (openfl exige longitudes iguales).
			NoteMods.deformVertex(line, centerX0 - rightX, centerY0 - rightY, centerX0, receptorX, receptorY, __def);
			final ax = __def[0], ay = __def[1]; // arriba-izq
			NoteMods.deformVertex(line, centerX0 + rightX, centerY0 + rightY, centerX0, receptorX, receptorY, __def);
			final bx = __def[0], by = __def[1]; // arriba-der
			NoteMods.deformVertex(line, centerX1 + rightX, centerY1 + rightY, centerX1, receptorX, receptorY, __def);
			final cxp = __def[0], cyp = __def[1]; // abajo-der
			NoteMods.deformVertex(line, centerX1 - rightX, centerY1 - rightY, centerX1, receptorX, receptorY, __def);
			final dx = __def[0], dy = __def[1]; // abajo-izq

			if (!__finite(ax) || !__finite(ay) || !__finite(bx) || !__finite(by) || !__finite(cxp) || !__finite(cyp) || !__finite(dx) || !__finite(dy))
			{
				lastError = 'vertice no finito';
				continue;
			}

			final baseIndex = Std.int(vertices.length / 2);

			vertices.push(ax);
			vertices.push(ay);
			vertices.push(bx);
			vertices.push(by);
			vertices.push(cxp);
			vertices.push(cyp);
			vertices.push(dx);
			vertices.push(dy);

			__sf.push(sfX);
			__sf.push(sfY);
			__sf.push(sfX);
			__sf.push(sfY);
			__sf.push(sfX);
			__sf.push(sfY);
			__sf.push(sfX);
			__sf.push(sfY);

			// Centro del quad ya deformado: en downscroll se espeja esto, no
			// cada vertice, para que la textura quede derecha.
			__quadY.push((ay + by + cyp + dy) * 0.25);

			final vTop = v0 + (v1 - v0) * t0;
			final vBottom = v0 + (v1 - v0) * t1;

			uvtData.push(u0);
			uvtData.push(vTop);
			uvtData.push(u1);
			uvtData.push(vTop);
			uvtData.push(u1);
			uvtData.push(vBottom);
			uvtData.push(u0);
			uvtData.push(vBottom);

			indices.push(baseIndex);
			indices.push(baseIndex + 1);
			indices.push(baseIndex + 2);

			indices.push(baseIndex);
			indices.push(baseIndex + 2);
			indices.push(baseIndex + 3);

			__quads++;
			added++;
		}

		if (added == 0)
		{
			if (lastError == '')
			{
				// Todos los tramos cayeron dentro de `eat`: el pedazo ya no existe,
				// la malla no lo dibuja y tampoco hay que dibujarlo como sprite.
				lastEaten = true;
				return false;
			}
			return false;
		}

		return true;
	}

	/**
	 * True si el numero es finito: un solo vertice NaN o infinito arruinaria
	 * el rectangulo de culling de la tira entera y las sustains de la linea
	 * desaparecerian sin error.
	 */
	static inline function __finite(v:Float):Bool
		return v == v && v != Math.POSITIVE_INFINITY && v != Math.NEGATIVE_INFINITY;

	public function drawStrip(?cameras:Array<FlxCamera>):Void
	{
		if (__quads == 0 || graphic == null) return;
		if (cameras == null || cameras.length == 0) return;

		this.cameras = cameras;
		draw();
	}

	/**
	 * Igual que `FlxStrip.draw()`, pero con los vertices ya en espacio de
	 * pantalla (resta el scroll de cada camara con el `scrollFactor` del
	 * pedazo) y sin `position`: asi el culling de flixel ve las coordenadas
	 * reales y no depende de un `scrollFactor` compartido por toda la tira.
	 */
	override public function draw():Void
	{
		if (alpha == 0 || graphic == null || __quads == 0) return;

		final cams = getCamerasLegacy();
		if (cams == null) return;

		for (camera in cams)
		{
			if (camera == null || !camera.visible || !camera.exists) continue;

			// En downscroll el `HudCamera` espeja la **posicion** de cada sprite
			// (`alterScreenPosition`), sin dar vuelta su contenido. La malla se
			// dibuja con `drawTriangles` y se saltaba ese espejo, asi que las
			// sustains salian al lado contrario de sus notas.
			final mirrorY = __flipsY(camera);
			final camHeight = camera.height;

			__screen.splice(0, __screen.length);
			for (q in 0...__quads)
			{
				final base = q * 8;
				// Lo que la camara espeja es la **caja** del sprite, no su
				// contenido: se compensa el centro del quad para que la textura
				// quede derecha, como un sprite espejado.
				final centerY = __quadY[q] - camera.scroll.y * __sf[base + 1];
				final reflect = camHeight - 2.0 * centerY;

				var i = base;
				while (i < base + 8)
				{
					final sy = vertices[i + 1] - camera.scroll.y * __sf[i + 1];
					__screen.push(vertices[i] - camera.scroll.x * __sf[i]);
					__screen.push(mirrorY ? reflect + sy : sy);
					i += 2;
				}
			}

			camera.drawTriangles(graphic, __screen, indices, uvtData, null, null, blend, false, antialiasing, colorTransform, null);
		}
	}

	/** True si la camara espeja la Y de cada sprite (downscroll de la HUD). */
	function __flipsY(camera:FlxCamera):Bool
	{
		if (!(camera is HudCamera)) return false;
		final hud:HudCamera = cast camera;
		if (!hud.downscroll) return false;
		final noFlip = hud.noFlip;
		return noFlip == null || !noFlip.contains(this);
	}

}
