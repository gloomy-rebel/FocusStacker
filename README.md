<p align="center">
  <img src="Resources/Logo.svg" width="144" alt="Focus Stacker logo">
</p>

<h1 align="center">Focus Stacker</h1>

<p align="center">
  <strong>From twenty half-sharp photos to one image that is sharp from front to back.</strong><br>
  Native focus stacking for macOS, built with Swift and Metal. No third-party libraries.
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-111827?style=for-the-badge&logo=apple&logoColor=white">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?style=for-the-badge&logo=swift&logoColor=white">
  <img alt="Metal" src="https://img.shields.io/badge/GPU-Metal-0A84FF?style=for-the-badge">
  <img alt="Zero dependencies" src="https://img.shields.io/badge/dependencies-0-2EA44F?style=for-the-badge">
  <img alt="English and Spanish" src="https://img.shields.io/badge/language-EN%20%C2%B7%20ES-A855F7?style=for-the-badge">
  <img alt="MIT license" src="https://img.shields.io/badge/license-MIT-F59E0B?style=for-the-badge">
</p>

<p align="center">
  <a href="#-get-started-in-a-minute">🚀 Get started</a> ·
  <a href="#-retouching">🎨 Retouching</a> ·
  <a href="#-formats">📦 Formats</a> ·
  <a href="#-command-line">💻 Command line</a> ·
  <a href="#-how-it-works">🧠 How it works</a>
</p>

<p align="center">
  <img src="docs/media/focus-stacker-demo.png" width="900" alt="Demo of Focus Stacker: stacking a series of photos and retouching the result">
</p>

With a macro lens or a wide aperture, only a thin slice of the scene is in focus.
Shoot a series while moving the focus plane, open it in Focus Stacker, and get a
single image where everything is sharp. If a detail still isn't right, **retouch it
with brushes**, copying from the photo that rendered it best.

<p align="center">
  <img src="docs/img/03-resultado.png" width="900" alt="Focus Stacker showing the result of stacking 52 photos with method C">
</p>

## ✨ Why you'll love it

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>⚡ Fast, on your GPU</h3>
      All the math runs on <b>Metal</b>. With 52 photos of 3014×4599 pixels, the
      three methods finish in 17 to 24 seconds on this machine.
    </td>
    <td width="50%" valign="top">
      <h3>🎛️ Three methods, your choice</h3>
      Weighted average, depth map and pyramid (A, B and C, in the spirit of Helicon
      Focus, but with our own algorithms).
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>🎞️ Watch the image being born</h3>
      While stacking, the app shows the photo being added and the result as it
      stands, or the depth map.
    </td>
    <td valign="top">
      <h3>🎨 Real retouching</h3>
      Copy, clone and erase brushes; size, hardness, color tolerance and
      brightness; undo by stroke or by whole operation.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>📷 Camera RAW</h3>
      Develops the RAW files Apple's libraries understand, with the settings of the
      middle photo locked for the whole series.
    </td>
    <td valign="top">
      <h3>🗂️ Photographic formats</h3>
      TIFF, PNG, JPEG, HEIC and more, at 16 bits where the format allows it. Camera
      data and GPS are copied only if you turn that on.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>💾 Your work is safe</h3>
      Save the project (<code>.fsproj</code>) and pick it up another day, with every
      brush stroke included.
    </td>
    <td valign="top">
      <h3>💻 App and terminal</h3>
      One library powers the desktop app and the <code>focusstack</code> tool, for
      batch processing. Available in English and Spanish, with zero dependencies.
    </td>
  </tr>
</table>

<p align="center">
  <img src="docs/img/02-apilando.png" width="900" alt="The app showing the photo being added and the result so far">
  <br>
  <sub>🎞️ Stacking 52 photos: the photo being added on the left, the result so far on the right</sub>
</p>

<p align="center">
  <img src="docs/img/04-retoque.png" width="900" alt="Retouch view with the source photo and the result in synchronized panes">
  <br>
  <sub>🎨 Retouching with two synchronized panes</sub>
</p>

> [!NOTE]
> It implements three methods inspired by Helicon Focus's A, B and C. These are our
> own implementations: Helicon's algorithms are proprietary.

## 🚀 Get started in a minute

### Requirements

- macOS 14 or later, with a Metal-capable GPU.
- Swift 6 (Xcode 16 or later) to build.

### Build and open

```bash
./scripts/build-app.sh
```

```bash
open "build/Focus Stacker.app"
```

1. Open a folder with **Open** (⌘O) or drag it onto the window.
2. Choose the method and adjust radius and smoothing (method C does not use the radius).
3. Click **Stack**.
4. Review the result (double-click: actual pixels; pinch or ⌘ + scroll: zoom).
5. Something not quite right? Open the **Retouch** view and paint with the photo
   that rendered it best (see below).
6. Save it with **Save…** (⌘S): the dialog lets you pick the format and, for lossy
   ones, the quality.

> [!TIP]
> The screenshots in this README come from a series of 52 photos of 3014×4599
> pixels, stacked with method C and smoothing set to 0. With the focus order already
> computed, the app stacks it in about 10 seconds.

<details>
<summary><b>🎞️ Stacking animation</b></summary>

While it works, the app shows the photo being added on one side and the animation
chosen in the settings on the other, and highlights that photo in the list. If the
window is narrow, the two panes stack vertically. When it finishes, the **final
image** appears.

- **Image being built** (default): the image as it stands. The first pass shows the
  weighted average (method A) or, at each pixel, the sharpest photo so far
  (method B); the second pass replaces it with the final composition. In A, the
  halos and background blotches visible in the first pass disappear in the second.
  In C you see the fusion of the photos added so far directly.
- **Depth map**, Helicon Focus style: black where no detail has been found yet and,
  where it has, from dark gray (first photos) to white (last ones). Tones are spread
  among the depths on screen according to the area they cover, so they stay
  distinguishable even when close; that is why areas already found darken when later
  ones appear. In A and B, when the first pass ends you see the final map, already
  filled in and smoothed. C has a single pass and only shows what has been found so
  far.

During alignment only the photo changes. With the test photos the animation adds
under a second in A and B and about two in C, and does not change the result.

The order and the alignment are computed once per folder, so trying other
parameters is much faster.

</details>

## 🎨 Retouching

With a result on screen, the **Retouch** view shows two panes with synchronized zoom
and scrolling: the chosen source photo (aligned with the result) on the left and the
result on the right, which you paint with three brushes.

<p align="center">
  <img src="docs/img/05-retoque-mapa.png" width="900" alt="Retouch view with the source map on: the red areas of the result come from the chosen source photo">
  <br>
  <sub>🗺️ The source map tints in red what comes from the chosen photo (_DSC0204 here); the panel names the photo under the pointer</sub>
</p>

- **Copy from source**: paints with the same area of the chosen photo.
- **Clone**: "Clone area" (source and target move together) or "Paint with pattern"
  (always copies the same spot). **⌥ click** sets the source. "Texture only" brings
  in the detail of the source and keeps the color of the target.
- **Erase**: brings back what the stack made.

Size, hardness, color tolerance (below 1, it only paints where the color is similar
to the one at the center of the brush) and brightness (±1 EV) are adjusted in the
panel.

| Action | Shortcut |
| --- | --- |
| Size | <kbd>[</kbd> <kbd>]</kbd> or <kbd>⌥</kbd> + scroll |
| Hardness · tolerance · brightness | <kbd>⌥</kbd><kbd>⇧</kbd> + scroll · <kbd>⇧</kbd> + scroll · <kbd>⌃</kbd> + scroll |
| Zoom | <kbd>⌘</kbd> + scroll or pinch; <kbd>0</kbd> fits the window |
| Source photo | <kbd>Page Up</kbd> / <kbd>Page Down</kbd>, the list, or <kbd>F9</kbd> for the photo under the pointer (also <kbd>⌘</kbd><kbd>U</kbd>) |
| Hide changes | hold the right button or <kbd>H</kbd> |
| Undo · redo | <kbd>⌘</kbd><kbd>Z</kbd> · <kbd>⇧</kbd><kbd>⌘</kbd><kbd>Z</kbd> per stroke; <kbd>⌥</kbd><kbd>⌘</kbd><kbd>Z</kbd> · <kbd>⇧</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>Z</kbd> per whole operation |
| Grid | <kbd>⌘</kbd><kbd>G</kbd> |

The name of the photo that the pixel under the pointer comes from appears in the
panel. "Show" highlights what comes from the current photo (source map) or paints
each pixel according to its photo (depth map). The source map is computed in all
three methods; in A and C it is approximate, because they blend several photos.

> [!TIP]
> **Save** includes the retouching (the suggested name ends in `_retouched`).
> Stacking again or opening another series asks before discarding it.

**Projects**: *File → Save Project…* (⇧⌘S) writes a `.fsproj` (JSON) with the photo
paths, the options, the alignment and every brush stroke. It stores no pixels: when
you open it (⇧⌘O, or by dragging it onto the window) the photos are stacked again
with the saved order and alignment and the strokes are replayed, so undo keeps
working. It warns you if a photo is missing or changed since it was saved. Using
another result as a source is not included.

## ⚙️ Settings

Open it with the gear button, from the **Focus Stacker** menu or with ⌘,.

| Setting | Options | Default |
| --- | --- | --- |
| Language | System default, English, Español | System default |
| Processing animation | Image being built, depth map | Image being built |
| Sort photos by focus | On, off | Off |
| Copy photo information | On, off | Off |
| Copy location (GPS) | On, off | Off |

The language changes instantly, without losing the photos or the result. The menus
and dialogs that macOS provides change when the app restarts. Changes to the
animation and the order apply from the next run.

With **Sort photos by focus** on, the app works out the order before aligning and the
photo list changes to show it. When off, the order by name is used.

The two copy settings are independent and, while they are off, the result carries no
data from the photos. They are copied from the middle photo of the series by name
(camera, lens, exposure, date, author and rights; with the second one, GPS and place
names). Maker notes and thumbnails are not copied, and the orientation is set to
"normal" because the pixels are already rotated. **JPEG 2000 and OpenEXR cannot
store this data** (PSD keeps the camera data but loses place names).

## 💻 Command line

```bash
swift build -c release
```

```bash
.build/release/focusstack ~/Desktop/focus_stacking_test_images -m a -o output/method_a.tif
```

```bash
.build/release/focusstack ~/Desktop/focus_stacking_test_images -m b -o output/method_b.png --depth-map output/depth_b.png
```

```bash
.build/release/focusstack ~/Desktop/focus_stacking_test_images -m c -o output/method_c.png
```

| Option | Effect | Default |
| --- | --- | --- |
| `-o`, `--output` | Result (required); the extension sets the format: `tif`, `png`, `jpg`, `heic`, `avif`, `psd`, `jp2`, `exr` | |
| `-m`, `--method` | `a`: weighted average; `b`: depth map; `c`: pyramid | `a` |
| `-r`, `--radius` | Area used to measure sharpness (1 to 64); C does not use it | 8 |
| `-s`, `--smoothing` | Smoothing of the transitions (0 to 32) | 4 |
| `--quality` | Quality for `jpg`, `heic`, `avif` and `jp2` (1 to 100) | 90 |
| `--depth-map` | Saves the depth map as `tif`, `png` or `psd` (method b only) | |
| `--metadata` | Copies camera, lens, exposure and date to the result | |
| `--gps` | Copies the location to the result | |
| `--sort-by-focus` | Works out the focus order, for unordered photos, and writes it | |
| `--no-align` | Does not align the images | |
| `--no-crop` | Does not crop to the common area | |

## 🌍 Languages

The app and the command line are in **English** and **Spanish**. By default they
follow the preferred language order of macOS (System Settings → General → Language
& Region); if none is available, English is used.

In the app you can pick another one in the settings. It is stored as the app's own
language in macOS, so it is the same setting that appears under Language & Region →
Applications. The command line always follows the system.

## 📦 Formats

### Input

| Type | Formats |
| --- | --- |
| Camera RAW | Everything macOS develops: DNG, Canon (CR2, CR3, CRW), Nikon (NEF, NRW), Sony (ARW, SRF, SR2), Fujifilm (RAF), Olympus (ORF), Panasonic (RW2), Pentax (PEF), Leica, Hasselblad, Phase One, Samsung, Kodak, Epson and others |
| Image | JPEG, PNG, TIFF, HEIC, HEIF, AVIF, JPEG XL, JPEG 2000, WebP, PSD, BMP, TGA, OpenEXR and Radiance HDR |

GIF, icons, game textures (KTX, DDS, ASTC, PVR), DICOM and PICT are not read: they
are not photographic formats or are not suitable for stacking.

- All the photos in a series must have the same size, depth and color profile, and
  RAW cannot be mixed with other formats.
- The camera **orientation** is respected: the image is rotated when read. If the
  flag changes midway through a series (camera pointing down), all photos are
  rotated like the middle photo by name.
- Bit depth and profile are preserved: 8 or 16 bits (10 bits, as in HEIC, count as
  16) and the RGB profile of each file. Grayscale, palette and other color spaces
  become sRGB; CMYK, OpenEXR, Radiance HDR and floating point become **16-bit Adobe
  RGB**, clipping what falls outside the range (no tone mapping). PQ and HLG are
  read in their standard dynamic range version.
- Transparency is composited over black.
- Photos are sorted by name, and that order must be the focus order unless
  automatic ordering is turned on.
- From a **folder**, if there are two or more RAW files only the RAW files are used
  (so the JPEGs the camera saves next to them do not get in); otherwise, the most
  numerous format (on a tie, the one that loses the least). Results saved with the
  default name (`stacked_a`, `apilado_c`…) are skipped, and the app tells you how
  many files were left out. With files chosen by hand on the command line they are
  used as given, and the output cannot overwrite either a photo of the series or an
  image that was left out.

<details>
<summary><b>📷 RAW: how it is developed</b></summary>

Each RAW is developed with Core Image (the same development as Preview and Photos)
to **16-bit Adobe RGB**, unscaled. So that the color does not change from photo to
photo, the white balance, tone, sharpening, noise reduction and lens correction are
read from the middle photo by name and applied equally to all of them. Version 8 of
the development is used when it exists, because later ones may download Apple
models. The result is repeatable on one system, but may change when macOS is
updated, and it does not match Lightroom's.

That macOS lists a camera does not guarantee all of its compression modes: if a
file cannot be developed, the error suggests using lossless compression. A damaged
or truncated RAW is developed as far as it goes, as in Preview.

</details>

### Output

| Format | Extension | Bits | Lossy | Photo data |
| --- | --- | --- | --- | --- |
| TIFF | `tif` | 8 or 16 | No | Yes |
| PNG | `png` | 8 or 16 | No | Yes |
| Photoshop | `psd` | 8 or 16 | No | Camera, no places |
| JPEG | `jpg` | 8 | Yes | Yes |
| HEIC | `heic` | 8 or 10 | Yes | Yes |
| AVIF | `avif` | 8 or 10 | Yes | Yes |
| JPEG 2000 | `jp2` | 8 | Yes | No |
| OpenEXR | `exr` | floating point, linear sRGB | No | No |

The color profile is kept in all of them, except OpenEXR, which stores linear
values (colors outside sRGB are kept as extended values). RAW, WebP and JPEG XL
cannot be saved. The depth map is only saved as PNG, TIFF or PSD, which keep its 16
bits. In AVIF, the maximum quality is capped at 99.

## 🧠 How it works

**Focus order** (optional). Two photos focused at similar distances have almost the
same areas sharp. The sharpness of each photo is measured on a grid and the photos
are arranged so that the differences between neighbors add up to as little as
possible. Of the two valid directions, the one closest to the order received is
chosen.

**Alignment.** It estimates scale, rotation, shift and exposure difference between
consecutive photos, giving more weight to the in-focus areas, and brings all of
them to the geometry of the middle photo. It then crops to the area covered by all
of them.

**Sharpness measure** (methods A and B). Modified Laplacian of the luminance,
averaged over a window of `radius` pixels. It is measured at full size, at 1/4 and
at 1/16, discounting the estimated noise, so that smooth or distant areas also get a
useful signal.

**Method A, weighted average.** Each pixel is the average of all photos, with a
weight that grows sharply with its sharpness relative to the best. That is only
applied where some photo has fine detail: in smooth areas or those that are always
out of focus, noise or the detail of a neighboring object would decide, so there it
is composed from the depth map, as in B, with a gradual transition.

**Method B, depth map.** It finds the sharpest photo at each pixel (interpolating
between neighbors), cleans the map with a median, fills the areas without detail
from the reliable ones, and composes the image from the two photos the map points
to. In the exported map, black is the first photo and white is the last.

A and B differ where there is detail: A averages several photos and B uses at most
two per pixel.

**Method C, pyramid.** It splits each photo into layers of detail, from the
finest to the low frequencies (Laplacian pyramid), and in each layer keeps what the
photos with the most detail at that point contribute. Smooth areas follow the detail
around them, so as not to leave halos, and where no photo stands out they are
averaged. It then rebuilds the image and limits the brightness of each pixel to what
it had in some photo. **Smoothing** changes the size of the area over which detail
is compared: less, sharper; more, more uniform transitions. It does not use the
radius or produce a depth map. The fusion does not depend on the order of the
photos, but the alignment does.

## 📊 Performance

52 photos of 4032×6048 (8 bits) on a MacBook with an M3 Pro, alignment included:

| Method | Time | Peak memory |
| --- | --- | --- |
| A | about 23 s | 3.0 GB |
| B | about 22 s | 3.0 GB |
| C | about 16 s | 2.1 GB (2.6 GB with the map animation) |

The focus order adds about 4.5 s and, in A and B, raises the peak to 3.3 GB.

With RAW (16 bits, development included), 16 NEF files of 6048×4024 with method A
take about 15 s and reach 3.0 GB; developing a 24-megapixel photo takes about 0.4 s.
The app and the command line develop two or three photos ahead of time while they
work (three with 16 GB of memory or more). A 16-bit RAW series uses more memory than
the same series at 8 bits. These figures come from copies of a single file, which
are good for measuring time and memory but not the quality of the stack.

## ⚠️ Limitations

> [!WARNING]
> Worth knowing before trusting the result blindly.

- Alignment is global. With handheld photos there is **parallax**: a nearby object
  moves relative to the background and halos or blotches may appear next to its
  edges. With a tripod or a focus rail it improves a lot.
- The focus order **can fail** with very little texture, big focus jumps or scenes
  with movement. Its parameters were tuned with the 52-photo test series, so with
  others it is worth checking the resulting list.
- Method C can give somewhat more contrast and highlights than A and B, and leaves
  out-of-focus areas softer. Its parameters were also tuned with the 52-photo test
  series.
- RAW development and stacking were tested with synthetic DNG files and with two NEF
  files from a Nikon Z6 II, which do not form a focus series: stacking a real RAW
  series and "High Efficiency" NEF files from other cameras are not verified.
- With RAW at 16 bits, memory and time use is higher than at 8 bits.
- The source map in retouching is approximate in methods A and C, because they blend
  several photos. Using another result as a source is not included.

## 🛠️ Development

```bash
swift test
```

Texts live in the code, in pairs: `localized("English", "Español")`.

```
Sources/FocusStackKit/    formats and RAW, alignment, Metal kernels and methods A, B and C
Sources/focusstack/       command line
Sources/FocusStackerApp/  SwiftUI app
Tests/                    tests with synthetic images
Resources/Logo.svg        logo; the app icon is made from it
scripts/build-app.sh      builds build/Focus Stacker.app (ad hoc signature)
scripts/make-icon.swift   turns the SVG into the icon sizes
```

## 📄 License

Released under the MIT License. See [LICENSE](LICENSE).
