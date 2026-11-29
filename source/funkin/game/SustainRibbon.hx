package funkin.game;

import flixel.FlxCamera;
import flixel.FlxStrip;
import flixel.graphics.FlxGraphic;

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
	/** Alto en pixeles de cada tramo de la malla. Mas chico = curva mas suave. */
	public static var step:Float = 12.0;

	/** Tramos maximos por pedazo de sustain (tope de vertices). */
	public static inline final MAX_SLICES:Int = 8;

	var strips:Array<RibbonStrip> = [];
	var __pieces:Int = 0;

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
	 * @return false si el pedazo no se pudo meter (sin atlas o sin strum): el
	 *         que llama lo dibuja como sprite normal.
	 */
	public function addPiece(note:Note):Bool
	{
		if (note.graphic == null || note.__strum == null) return false;

		__getStrip(note.graphic).addPiece(note);
		__pieces++;
		return true;
	}

	/** Dibuja la malla completa (una pasada por atlas). */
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
 * Una `FlxStrip` por atlas. Los vertices van en espacio de dibujo (las mismas
 * coordenadas que usan las notas antes de la camara) y la tira se posiciona en
 * `0,0` con el mismo `scrollFactor` que las notas, asi que la camara la mueve
 * igual que a un sprite.
 */
class RibbonStrip extends FlxStrip
{
	var __quads:Int = 0;

	// Buffers reusados: no se asigna ni un array por frame.
	var __quad:Array<Float> = [0.0, 0.0, 0.0, 0.0, 0.0];
	var __def:Array<Float> = [0.0, 0.0];

	public function new()
	{
		super();
		antialiasing = true;
	}

	public function begin():Void
	{
		__quads = 0;
		vertices.length = 0;
		indices.length = 0;
		uvtData.length = 0;
	}

	public function addPiece(note:Note):Void
	{
		// Frame **sin** recortar: el pedazo ya comido se corta mas abajo por
		// geometria (`eat`); si se usara `note.frame` el uv vendria recortado
		// por `clipRect` y el corte se aplicaria dos veces.
		final frameIndex = note.animation != null ? note.animation.frameIndex : -1;
		final frame = (note.frames != null && frameIndex >= 0) ? note.frames.frames[frameIndex] : note.frame;
		if (frame == null) return;

		// Quad del pedazo tal como lo dibujaria `Note.draw()` sin mods.
		note.__getDrawQuad(__quad);
		final cx = __quad[0], cy = __quad[1];
		var hw = __quad[2], hh = __quad[3];
		final angle = __quad[4];
		if (hw == 0.0 || hh == 0.0) return;

		// `flipX`/`flipY` en flixel espejan el quad; aca se espeja igual para
		// que el uv siga apuntando a la misma esquina del frame.
		if (note.flipX) hw = -hw;
		if (note.flipY) hh = -hh;

		final strum = note.__strum;
		final receptorX = strum.x + strum.width * 0.5;
		final receptorY = strum.y + strum.height * 0.5;
		final line = note.strumLine;

		if (__quads == 0)
		{
			// Propiedades comunes a la linea; el alpha es uno solo para toda la
			// malla porque drawTriangles no tiene color por vertice.
			alpha = note.alpha * NoteMods.alphaAt(line, Math.abs(cy - receptorY));
			blend = note.blend;
			antialiasing = note.antialiasing;
			scrollFactor.set(note.scrollFactor.x, note.scrollFactor.y);
			x = 0.0;
			y = 0.0;
			offset.set(0, 0);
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

		final uv = frame.uv;
		final u0 = uv.x, u1 = uv.x + uv.width;
		final v0 = uv.y, v1 = uv.y + uv.height;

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

			final baseIndex = Std.int(vertices.length / 2);

			// arriba-izq
			NoteMods.deformVertex(line, centerX0 - rightX, centerY0 - rightY, centerX0, receptorX, receptorY, __def);
			vertices.push(__def[0]);
			vertices.push(__def[1]);

			// arriba-der
			NoteMods.deformVertex(line, centerX0 + rightX, centerY0 + rightY, centerX0, receptorX, receptorY, __def);
			vertices.push(__def[0]);
			vertices.push(__def[1]);

			// abajo-der
			NoteMods.deformVertex(line, centerX1 + rightX, centerY1 + rightY, centerX1, receptorX, receptorY, __def);
			vertices.push(__def[0]);
			vertices.push(__def[1]);

			// abajo-izq
			NoteMods.deformVertex(line, centerX1 - rightX, centerY1 - rightY, centerX1, receptorX, receptorY, __def);
			vertices.push(__def[0]);
			vertices.push(__def[1]);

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
		}
	}

	public function drawStrip(?cameras:Array<FlxCamera>):Void
	{
		if (__quads == 0 || graphic == null) return;
		if (cameras == null || cameras.length == 0) return;

		this.cameras = cameras;
		draw();
	}
}
