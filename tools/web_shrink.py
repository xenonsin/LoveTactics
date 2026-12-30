"""Shrink the DEBUG web bundle's two heaviest kinds of asset, for tools/web-build.ps1.

Run for a dev build only: the release bundle ships the tree's art and music untouched (the author's
call, 2026-12-29 -- the debug page is the one re-published every session, so it is where the
download weight is paid over and over).

The web page downloads the whole .love before Play, so every megabyte here is a megabyte of
first-visit wait. Measured 2026-12-29 the debug bundle was 46 MB compressed and nearly all of it
was art and music: five music tracks at 192 kbps (17.9 MB) and 2,838 icon and token PNGs stored
as 32-bit RGBA (20.7 MB). Neither format compresses further inside the zip.

  * Music (any .ogg over MUSIC_MIN bytes) is re-encoded to Vorbis at libsndfile compression
    level 0.8, which measures about 82 kbps against the sources' 192. A soundtrack played
    through a browser tab does not hear the difference; the download does.
  * Every .png under assets/ is palette-quantized with libimagequant (the library inside
    pngquant), 256 colours with dithering. The octree quantizer PIL ships was tried first and
    rejected: it bands the soft glow behind every ability icon into visible rings. LOVE loads a
    paletted PNG as RGBA, so nothing in the game sees a different image type.

  * The composed token skins (assets/chars/*_bone.png, *_crowned.png) are skipped, because the
    dev bundle leaves them out altogether: models/skin_bake.lua redraws one from its base token,
    stamping the mark this script cuts once per skin into build/web-shrink/extra/.

A shrunk file is kept only when it is SMALLER than its source; otherwise the source ships as-is.

The output goes to build/web-shrink/<same relative path>, and the packager prefers a file there
over the tree's copy. assets/ is never written: it is the desktop game's art, and the desktop
build has no download to save. The cache is keyed on the source's mtime -- a shrunk file older
than its source is rebuilt, so a re-run of `. art-build` is picked up on the next web build and
an unchanged tree costs a directory walk.

Needs: pip install soundfile imagequant pillow
Usage: python tools/web_shrink.py            (from the project root)
"""
import io
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, 'assets')
OUT = os.path.join(ROOT, 'build', 'web-shrink')

MUSIC_MIN = 200 * 1024     # the sound effects are ~10 KB each; only the music is worth re-encoding
VORBIS_LEVEL = 0.8         # libsndfile 0..1, higher is smaller; 0.7 measured ~96 kbps on hub.ogg, 0.8 ~82
BLOCK = 4096               # write Vorbis in blocks: one whole-track write overflows libsndfile's
                           # stack on Windows (0xC00000FD, no message)


def fresh(src, dst):
    return os.path.exists(dst) and os.path.getmtime(dst) >= os.path.getmtime(src)


def write_atomic(dst, data):
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    tmp = dst + '.tmp'
    with open(tmp, 'wb') as f:
        f.write(data)
    os.replace(tmp, dst)


def shrink_png(src, dst):
    import imagequant
    from PIL import Image
    with Image.open(src) as im:
        q = imagequant.quantize_pil_image(im.convert('RGBA'), dithering_level=1.0,
                                          max_colors=256, min_quality=70, max_quality=95)
    buf = io.BytesIO()
    q.save(buf, 'PNG', optimize=True)
    return buf.getvalue()


def shrink_ogg(src, dst):
    import soundfile as sf
    info = sf.info(src)
    tmp = dst + '.enc.ogg'
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    with sf.SoundFile(src) as r, sf.SoundFile(tmp, 'w', info.samplerate, info.channels,
                                              format='OGG', subtype='VORBIS',
                                              compression_level=VORBIS_LEVEL) as w:
        for block in r.blocks(blocksize=BLOCK):
            w.write(block)
    with open(tmp, 'rb') as f:
        data = f.read()
    os.remove(tmp)
    return data


# The skin marks models/skin_bake.lua stamps onto a token it recolours. The disc char_compose draws at
# (124, 396) r80 with a 10px stroke on its 512 canvas sits at (62, 198) r42.5 on the shipped 256 token,
# and it is opaque, so it is the same pixels on every variant: cut it out of the first one found.
MARK_BOX = (18, 154, 106, 242)     # SkinBake.MARK_X/MARK_Y are the first two
MARK_CENTRE, MARK_R = (62, 198), 42.5
SKINS = ('bone', 'crowned')


def cut_marks():
    from PIL import Image
    chars = os.path.join(ASSETS, 'chars')
    for skin in SKINS:
        dst = os.path.join(OUT, 'extra', 'assets', 'chars', 'skins', skin + '.png')
        donors = sorted(f for f in os.listdir(chars) if f.endswith('_' + skin + '.png'))
        if not donors:
            print('web_shrink: no *_%s.png to cut a mark from' % skin, file=sys.stderr)
            return 1
        src = os.path.join(chars, donors[0])
        if fresh(src, dst):
            continue
        with Image.open(src) as im:
            if im.size != (256, 256):
                print('web_shrink: %s is %s, the mark box assumes 256x256' % (donors[0], im.size),
                      file=sys.stderr)
                return 1
            crop = im.convert('RGBA').crop(MARK_BOX)
        px = crop.load()
        ox, oy = MARK_BOX[0], MARK_BOX[1]
        for y in range(crop.height):
            for x in range(crop.width):
                d = ((x + ox + 0.5 - MARK_CENTRE[0]) ** 2 + (y + oy + 0.5 - MARK_CENTRE[1]) ** 2) ** 0.5
                cover = max(0.0, min(1.0, MARK_R + 0.5 - d))
                r, g, b, a = px[x, y]
                px[x, y] = (r, g, b, int(a * cover + 0.5))
        buf = io.BytesIO()
        crop.save(buf, 'PNG', optimize=True)
        write_atomic(dst, buf.getvalue())
    return 0


def main():
    if not os.path.isdir(ASSETS):
        print('web_shrink: no assets/ -- run the art build first', file=sys.stderr)
        return 1
    built = cached = kept = 0
    before = after = 0
    for dirpath, _, files in os.walk(ASSETS):
        for name in files:
            src = os.path.join(dirpath, name)
            size = os.path.getsize(src)
            lower = name.lower()
            if lower.endswith('_bone.png') or lower.endswith('_crowned.png'):
                continue          # left out of the dev bundle; see the header
            if lower.endswith('.png'):
                fn = shrink_png
            elif lower.endswith('.ogg') and size >= MUSIC_MIN:
                fn = shrink_ogg
            else:
                continue
            rel = os.path.relpath(src, ROOT)
            dst = os.path.join(OUT, rel)
            marker = dst + '.keep'    # "the source was smaller": remembered so it is not re-tried
            if fresh(src, dst):
                cached += 1
                before += size
                after += os.path.getsize(dst)
                continue
            if fresh(src, marker):
                cached += 1
                before += size
                after += size
                continue
            data = fn(src, dst)
            before += size
            if len(data) < size:
                write_atomic(dst, data)
                if os.path.exists(marker):
                    os.remove(marker)
                after += len(data)
                built += 1
            else:
                if os.path.exists(dst):
                    os.remove(dst)
                write_atomic(marker, b'')
                after += size
                kept += 1
    if cut_marks():
        return 1
    print('web_shrink: %d shrunk, %d cached, %d kept as-is; %.1f MB -> %.1f MB'
          % (built, cached, kept, before / 1e6, after / 1e6))
    return 0


if __name__ == '__main__':
    sys.exit(main())
