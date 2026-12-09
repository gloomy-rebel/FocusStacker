<p align="center">
  <img src="Resources/Logo.svg" width="144" alt="Logo de Focus Stacker">
</p>

<h1 align="center">Focus Stacker</h1>

<p align="center">
  <strong>De veinte fotos a medias, una imagen nítida de principio a fin.</strong><br>
  Focus stacking nativo para macOS, con Swift y Metal. Sin librerías de terceros.
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-111827?style=for-the-badge&logo=apple&logoColor=white">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?style=for-the-badge&logo=swift&logoColor=white">
  <img alt="Metal" src="https://img.shields.io/badge/GPU-Metal-0A84FF?style=for-the-badge">
  <img alt="Sin dependencias" src="https://img.shields.io/badge/dependencias-0-2EA44F?style=for-the-badge">
  <img alt="Español e inglés" src="https://img.shields.io/badge/idioma-ES%20%C2%B7%20EN-A855F7?style=for-the-badge">
</p>

<p align="center">
  <a href="#-empezar-en-un-minuto">🚀 Empezar</a> ·
  <a href="#-retoque">🎨 Retoque</a> ·
  <a href="#-formatos">📦 Formatos</a> ·
  <a href="#-línea-de-comandos">💻 Línea de comandos</a> ·
  <a href="#-cómo-funciona">🧠 Cómo funciona</a>
</p>

<p align="center">
  <img src="docs/img/03-resultado.png" width="900" alt="Focus Stacker mostrando el resultado de apilar 52 fotos con el método C">
</p>

Con un objetivo macro o un diafragma abierto, solo una franja de la escena sale
enfocada. Haz una serie de fotos moviendo el plano de enfoque, ábrela en Focus
Stacker y obtén una sola imagen donde todo está nítido. Después, si algún detalle
no te convence, **retócalo con pinceles** copiando de la foto que mejor lo tiene.

## ✨ Por qué te va a gustar

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>⚡ Rápido, y en tu GPU</h3>
      Todo el cálculo corre en <b>Metal</b>. Con 52 fotos de 3014×4599 píxeles, los
      tres métodos terminan en 17 a 24 segundos en este equipo.
    </td>
    <td width="50%" valign="top">
      <h3>🎛️ Tres métodos, tú eliges</h3>
      Media ponderada, mapa de profundidad y pirámide (A, B y C, en el espíritu de
      Helicon Focus, pero con algoritmos propios).
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>🎞️ Ves cómo nace la imagen</h3>
      Mientras apila, la app enseña la foto que entra y el resultado tal como va
      quedando, o el mapa de profundidad.
    </td>
    <td valign="top">
      <h3>🎨 Retoque de verdad</h3>
      Pinceles de copia, clonado y borrador; tamaño, dureza, tolerancia de color y
      brillo; deshacer por pincelada u operación.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>📷 RAW de cámara</h3>
      Revela los RAW que entienden las bibliotecas de Apple, con los ajustes de la
      foto central bloqueados para toda la serie.
    </td>
    <td valign="top">
      <h3>🗂️ Formatos fotográficos</h3>
      TIFF, PNG, JPEG, HEIC y más, en 16 bits donde el formato lo permite. Los datos
      de cámara y el GPS se copian solo si tú lo activas.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>💾 Tu trabajo no se pierde</h3>
      Guarda el proyecto (<code>.fsproj</code>) y sigue otro día, con todas las
      pinceladas.
    </td>
    <td valign="top">
      <h3>💻 App y terminal</h3>
      La misma librería mueve la app y la herramienta <code>focusstack</code>, para
      procesar series por lotes. En español e inglés, y con cero dependencias.
    </td>
  </tr>
</table>

<p align="center">
  <img src="docs/img/02-apilando.png" width="440" alt="La app enseña la foto que se incorpora y el resultado en curso">
  <img src="docs/img/04-retoque.png" width="440" alt="Vista de retoque con la foto de origen y el resultado en paneles sincronizados">
</p>
<p align="center"><sub>🎞️ El apilado de 52 fotos en marcha &nbsp;·&nbsp; 🎨 El retoque con dos paneles sincronizados</sub></p>

> [!NOTE]
> Implementa tres métodos inspirados en los A, B y C de Helicon Focus. Son
> implementaciones propias: los algoritmos de Helicon son propietarios.

## 🚀 Empezar en un minuto

### Requisitos

- macOS 14 o posterior, con una GPU compatible con Metal.
- Swift 6 (Xcode 16 o posterior) para compilar.

### Compilar y abrir

```bash
./scripts/build-app.sh
```

```bash
open "build/Focus Stacker.app"
```

1. Abre una carpeta con **Abrir** (*Open*, ⌘O) o arrástrala a la ventana.
2. Elige el método y ajusta radio y suavizado (el método C no usa el radio).
3. Pulsa **Apilar** (*Stack*).
4. Revisa el resultado (doble clic: píxeles reales; pellizco o ⌘ + rueda: zoom).
5. ¿Algo no te convence? Abre la vista **Retoque** (*Retouch*) y pinta con la foto
   que mejor lo tenga (más abajo).
6. Guárdalo con **Guardar…** (*Save…*, ⌘S): en el diálogo se elige el formato y,
   en los que pierden calidad, cuánta.

> [!TIP]
> Las capturas de este README son de una serie de 52 fotos de 3014×4599 píxeles,
> con el método C y el suavizado en 0. Con el orden por enfoque ya calculado, la
> app la apila en unos 10 segundos.

<details>
<summary><b>🎞️ Animación del apilado</b></summary>

Mientras procesa, la app muestra a un lado la foto que se está incorporando y al
otro la animación elegida en la configuración, y marca esa foto en la lista. Si
la ventana es estrecha, los dos paneles se colocan uno encima del otro. Al
terminar aparece la **imagen final**.

- **Resultado en curso** (predeterminada): la imagen tal como va quedando. La primera pasada
  enseña la media ponderada (método A) o, en cada píxel, la foto más nítida hasta
  el momento (método B); la segunda lo va sustituyendo por la composición final.
  En A, los halos y manchas del fondo que se vean en la primera pasada
  desaparecen en la segunda. En C se ve directamente la fusión de las fotos
  incorporadas.
- **Mapa de profundidad**, al estilo de Helicon Focus: negro
  donde aún no se ha encontrado detalle y, donde sí, del gris oscuro (primeras
  fotos) al blanco (últimas). Los tonos se reparten entre las profundidades que
  hay en pantalla, según la superficie que ocupan, para que se distingan aunque
  sean cercanas; por eso las zonas ya encontradas se oscurecen cuando aparecen
  otras posteriores. En A y B, al acabar la primera pasada se ve el mapa
  definitivo, ya relleno y suavizado. C tiene una sola pasada y muestra solo lo
  que se va encontrando.

Durante el alineado solo cambia la foto. La animación añade, con las fotos de
prueba, menos de un segundo en A y B y unos dos en C, y no cambia el resultado.

El orden y el alineado se calculan una vez por carpeta, así que probar otros
parámetros es bastante más rápido.

</details>

## 🎨 Retoque

Con un resultado en pantalla, la vista **Retoque** muestra dos paneles con zoom y
desplazamiento sincronizados: a la izquierda la foto de origen elegida (alineada
con el resultado) y a la derecha el resultado, que se pinta con tres pinceles.

- **Copiar del origen**: pinta con la misma zona de la foto elegida.
- **Clonar**: «clonar zona» (origen y destino se mueven juntos) o «pintar con
  patrón» (copia siempre el mismo punto). **⌥ clic** fija el origen. «Solo textura»
  trae el detalle del origen y conserva el color del destino.
- **Borrar**: devuelve lo que hizo el apilado.

Tamaño, dureza, tolerancia de color (con menos de 1 solo se pinta donde el color se
parece al del centro del pincel) y brillo (±1 EV) se ajustan en el panel.

| Acción | Atajo |
| --- | --- |
| Tamaño | <kbd>[</kbd> <kbd>]</kbd> o <kbd>⌥</kbd> + rueda |
| Dureza · tolerancia · brillo | <kbd>⌥</kbd><kbd>⇧</kbd> + rueda · <kbd>⇧</kbd> + rueda · <kbd>⌃</kbd> + rueda |
| Zoom | <kbd>⌘</kbd> + rueda o pellizco; <kbd>0</kbd> ajusta a la ventana |
| Foto de origen | <kbd>Re Pág</kbd> / <kbd>Av Pág</kbd>, la lista, o <kbd>F9</kbd> para la foto bajo el puntero (también <kbd>⌘</kbd><kbd>U</kbd>) |
| Ocultar los cambios | mantener el botón derecho o <kbd>H</kbd> |
| Deshacer · rehacer | <kbd>⌘</kbd><kbd>Z</kbd> · <kbd>⇧</kbd><kbd>⌘</kbd><kbd>Z</kbd> por pincelada; <kbd>⌥</kbd><kbd>⌘</kbd><kbd>Z</kbd> · <kbd>⇧</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>Z</kbd> por operación completa |
| Cuadrícula | <kbd>⌘</kbd><kbd>G</kbd> |

El nombre de la foto de la que sale el píxel bajo el puntero aparece en el panel.
«Mostrar» resalta lo que viene de la foto actual (mapa de origen) o pinta cada píxel
según su foto (mapa de profundidad). El mapa de origen se calcula en los tres
métodos; en A y C es aproximado, porque mezclan varias fotos.

> [!TIP]
> **Guardar** incluye el retoque (el nombre propuesto lleva `_retocado`). Procesar
> de nuevo o abrir otra serie avisa antes de descartarlo.

**Proyectos**: *Archivo → Guardar proyecto…* (⇧⌘S) escribe un `.fsproj` (JSON) con
las rutas de las fotos, las opciones, el alineado y todas las pinceladas. No guarda
píxeles: al abrirlo (⇧⌘O, o arrastrándolo a la ventana) se apila otra vez con el orden
y el alineado guardados y se repiten las pinceladas, así que el deshacer sigue
funcionando. Avisa si falta alguna foto o si cambió desde que se guardó. No está
incluido usar otro resultado como origen.

## ⚙️ Configuración

Se abre con el botón del engranaje, desde el menú **Focus Stacker** o con ⌘,.

| Ajuste | Opciones | Predeterminado |
| --- | --- | --- |
| Idioma (*Language*) | Del sistema, English, Español | Del sistema |
| Animación al procesar (*Processing animation*) | Resultado en curso, mapa de profundidad | Resultado en curso |
| Ordenar las fotos por enfoque (*Sort photos by focus*) | Activado, desactivado | Desactivado |
| Copiar datos de la foto (*Copy photo information*) | Activado, desactivado | Desactivado |
| Copiar ubicación (GPS) (*Copy location (GPS)*) | Activado, desactivado | Desactivado |

El idioma cambia al instante, sin perder las fotos ni el resultado. Los menús y
diálogos que pone macOS cambian al reiniciar la app. Los cambios de animación y
de orden se aplican desde el siguiente proceso.

Con **Ordenar las fotos por enfoque** activado, la app averigua el orden antes de
alinear y la lista de fotos pasa a mostrarlo. Desactivado, se usa el orden por
nombre.

Los dos ajustes de copia son independientes y, mientras estén desactivados, el
resultado no lleva ningún dato de las fotos. Se copian de la foto central de la
serie por nombre (cámara, objetivo, exposición, fecha, autor y derechos; con el
segundo, el GPS y los nombres de lugar). No se copian las notas del fabricante ni
las miniaturas, y la orientación se pone en «normal» porque los píxeles ya
están girados. **JPEG 2000 y OpenEXR no pueden guardar estos datos** (PSD guarda
los de la cámara pero pierde los nombres de lugar).

## 💻 Línea de comandos

```bash
swift build -c release
```

```bash
.build/release/focusstack ~/Desktop/focus_stacking_test_images -m a -o output/metodo_a.tif
```

```bash
.build/release/focusstack ~/Desktop/focus_stacking_test_images -m b -o output/metodo_b.png --depth-map output/profundidad_b.png
```

```bash
.build/release/focusstack ~/Desktop/focus_stacking_test_images -m c -o output/metodo_c.png
```

| Opción | Efecto | Por defecto |
| --- | --- | --- |
| `-o`, `--output` | Resultado (obligatorio); la extensión fija el formato: `tif`, `png`, `jpg`, `heic`, `avif`, `psd`, `jp2`, `exr` | |
| `-m`, `--method` | `a`: media ponderada; `b`: mapa de profundidad; `c`: pirámide | `a` |
| `-r`, `--radius` | Área en la que se mide la nitidez (1 a 64); C no la usa | 8 |
| `-s`, `--smoothing` | Suavizado de las transiciones (0 a 32) | 4 |
| `--quality` | Calidad de `jpg`, `heic`, `avif` y `jp2` (1 a 100) | 90 |
| `--depth-map` | Guarda el mapa de profundidad en `tif`, `png` o `psd` (solo método b) | |
| `--metadata` | Copia cámara, objetivo, exposición y fecha al resultado | |
| `--gps` | Copia la ubicación al resultado | |
| `--sort-by-focus` | Averigua el orden de enfoque, para fotos desordenadas, y lo escribe | |
| `--no-align` | No alinea las imágenes | |
| `--no-crop` | No recorta al área común | |

## 🌍 Idiomas

La app y la línea de comandos están en **inglés** y **español**. De forma
predeterminada siguen el orden de idiomas preferidos de macOS (Ajustes del
Sistema → General → Idioma y región); si ninguno está disponible, se usa inglés.

En la app se puede elegir otro en la configuración. Se guarda como el idioma
propio de la app en macOS, así que es el mismo ajuste que aparece en Idioma y
región → Aplicaciones. La línea de comandos sigue siempre al sistema.

## 📦 Formatos

### Entrada

| Tipo | Formatos |
| --- | --- |
| RAW de cámara | Todos los que revela macOS: DNG, Canon (CR2, CR3, CRW), Nikon (NEF, NRW), Sony (ARW, SRF, SR2), Fujifilm (RAF), Olympus (ORF), Panasonic (RW2), Pentax (PEF), Leica, Hasselblad, Phase One, Samsung, Kodak, Epson y otros |
| Imagen | JPEG, PNG, TIFF, HEIC, HEIF, AVIF, JPEG XL, JPEG 2000, WebP, PSD, BMP, TGA, OpenEXR y Radiance HDR |

No se leen GIF, iconos, texturas de videojuegos (KTX, DDS, ASTC, PVR), DICOM ni
PICT: no son formatos fotográficos o no sirven para apilar.

- Todas las fotos de una serie deben tener el mismo tamaño, profundidad y perfil
  de color, y no se pueden mezclar RAW con otros formatos.
- Se respeta la **orientación** de la cámara: la imagen se gira al leerla. Si la
  marca cambia a mitad de serie (cámara apuntando hacia abajo), todas se giran
  como la foto central por nombre.
- La profundidad de bits y el perfil se conservan: 8 o 16 bits (10 bits, como en
  HEIC, cuentan como 16) y el perfil RGB de cada archivo. Escala de grises, con
  paleta y otros espacios pasan a sRGB; CMYK, OpenEXR, Radiance HDR y coma
  flotante pasan a **Adobe RGB de 16 bits**, recortando lo que se sale del rango
  (sin mapa de tonos). PQ y HLG se leen en su versión de rango estándar.
- La transparencia se compone sobre negro.
- Se ordenan por nombre, y ese orden debe ser el de enfoque, salvo que se active
  el orden automático.
- De una **carpeta**, si hay dos o más RAW se usan solo los RAW (así no entran los
  JPEG que la cámara guarda a su lado); si no, el formato más numeroso (a igualdad,
  el que menos pierde). Se omiten los resultados guardados con el nombre
  predeterminado (`stacked_a`, `apilado_c`…) y se indica cuántos archivos
  quedaron fuera. Con archivos elegidos a mano en la línea de comandos se usan
  tal cual, y la salida no puede sobrescribir ni una foto de la serie ni una
  imagen que se quedó fuera.

<details>
<summary><b>📷 RAW: cómo se revela</b></summary>

Cada RAW se revela con Core Image (el mismo revelado que Vista Previa y Fotos) a
**Adobe RGB de 16 bits**, sin escalar. Para que el color no cambie de una foto a
otra, el balance de blancos, el tono, el enfoque, la reducción de ruido y la
corrección de lente se leen de la foto central por nombre y se aplican iguales a
todas. Se usa la versión 8 del revelado cuando existe, porque las posteriores
pueden descargar modelos de Apple. El resultado es repetible en un mismo sistema,
pero puede cambiar al actualizar macOS, y no coincide con el de Lightroom.

Que macOS liste una cámara no garantiza todos sus modos de compresión: si un
archivo no se puede revelar, el error sugiere usar compresión sin pérdida.
Un RAW dañado o cortado se revela hasta donde llegue, como en Vista Previa.

</details>

### Salida

| Formato | Extensión | Bits | Pérdida | Datos de la foto |
| --- | --- | --- | --- | --- |
| TIFF | `tif` | 8 o 16 | No | Sí |
| PNG | `png` | 8 o 16 | No | Sí |
| Photoshop | `psd` | 8 o 16 | No | Cámara, sin lugares |
| JPEG | `jpg` | 8 | Sí | Sí |
| HEIC | `heic` | 8 o 10 | Sí | Sí |
| AVIF | `avif` | 8 o 10 | Sí | Sí |
| JPEG 2000 | `jp2` | 8 | Sí | No |
| OpenEXR | `exr` | coma flotante, sRGB lineal | No | No |

El perfil de color se conserva en todos, salvo en OpenEXR, que guarda valores
lineales (los colores fuera de sRGB se mantienen como valores extendidos). No se
puede guardar RAW, WebP ni JPEG XL. El mapa de profundidad solo se guarda en PNG,
TIFF o PSD, que conservan sus 16 bits. En AVIF, la calidad máxima se limita a 99.

## 🧠 Cómo funciona

**Orden por enfoque** (opcional). Dos fotos enfocadas a distancias parecidas
tienen nítidas casi las mismas zonas. De cada foto se mide la nitidez en una
rejilla y se colocan de modo que las diferencias entre vecinas sumen lo menos
posible. De los dos sentidos válidos se elige el más parecido al orden recibido.

**Alineado.** Estima escala, rotación, desplazamiento y diferencia de exposición
entre fotos consecutivas, dando más peso a las zonas enfocadas, y lleva todas a
la geometría de la foto central. Después recorta al área que cubren todas.

**Medida de nitidez** (métodos A y B). Laplaciano modificado de la
luminancia, promediado en una ventana de `radius` píxeles. Se mide a tamaño
completo, a 1/4 y a 1/16, descontando el ruido estimado, para que las zonas
suaves o lejanas también tengan una señal útil.

**Método A, media ponderada.** Cada píxel es la media de todas las fotos, con un
peso que crece con fuerza según su nitidez relativa a la mejor. Eso solo se
aplica donde alguna foto tiene detalle fino: en las zonas lisas o siempre
desenfocadas decidirían el ruido o el detalle de un objeto vecino, así que ahí se
compone con el mapa de profundidad, como en B, con una transición gradual.

**Método B, mapa de profundidad.** Busca en cada píxel la foto más nítida (con
interpolación entre vecinas), limpia el mapa con una mediana, rellena las zonas
sin detalle a partir de las fiables y compone la imagen a partir de las dos fotos
que indica el mapa. En el mapa exportado, negro es la primera foto y blanco la
última.

A y B se diferencian donde hay detalle: A promedia varias fotos y B usa como
mucho dos por píxel.

**Método C, pirámide.** Separa cada foto en capas de detalle, de la más fina a las
frecuencias bajas (pirámide laplaciana), y en cada capa se queda con lo que
aportan las fotos con más detalle en ese punto. Las zonas lisas siguen al detalle
que tienen alrededor, para no dejar halos, y donde ninguna foto destaca se
promedian. Después recompone la imagen y limita el brillo de cada píxel al que
tuvo en alguna foto. El **suavizado** cambia el tamaño de la zona en la que se
compara el detalle: menos, más nítido; más, transiciones más uniformes. No usa el
radio ni genera mapa de profundidad. La fusión no depende del orden de las fotos,
pero el alineado sí.

## 📊 Rendimiento

52 fotos de 4032×6048 (8 bits) en un MacBook con M3 Pro, incluido el alineado:

| Método | Tiempo | Pico de memoria |
| --- | --- | --- |
| A | unos 23 s | 3,0 GB |
| B | unos 22 s | 3,0 GB |
| C | unos 16 s | 2,1 GB (2,6 GB con la animación del mapa) |

El orden por enfoque añade unos 4,5 s y en A y B sube el pico a 3,3 GB.

Con RAW (16 bits, revelado incluido), 16 NEF de 6048×4024 con el método A tardan
unos 15 s y llegan a 3,0 GB; revelar una foto de 24 megapíxeles lleva unos 0,4 s.
La app y la línea de comandos revelan por adelantado dos o tres fotos mientras
procesan (tres con 16 GB de memoria o más). Una serie RAW de 16 bits gasta más
memoria que la misma serie en 8 bits. Estas cifras salen de copias de un mismo
archivo, que sirven para medir tiempo y memoria pero no la calidad del apilado.

## ⚠️ Limitaciones

> [!WARNING]
> Conviene conocerlas antes de fiarse a ciegas del resultado.

- El alineado es global. Con fotos a pulso hay **paralaje**: un objeto cercano se
  mueve respecto al fondo y pueden quedar halos o manchas junto a sus bordes. Con
  trípode o raíl de enfoque mejora mucho.
- El orden por enfoque **puede fallar** con muy poca textura, saltos grandes de
  enfoque o escenas con movimiento. Sus parámetros se ajustaron con la serie de 52
  fotos de prueba, así que con otras conviene revisar la lista resultante.
- El método C puede dar algo más de contraste y brillos que A y B, y deja más
  suaves las zonas desenfocadas. Sus parámetros también se ajustaron con la serie
  de 52 fotos de prueba.
- El revelado RAW y el apilado se probaron con DNG sintéticos y con dos NEF de una
  Nikon Z6 II, que no forman una serie de enfoque: el apilado de una serie RAW
  real y los NEF «High Efficiency» de otras cámaras no están verificados.
- Con RAW y 16 bits el gasto de memoria y tiempo es mayor que con 8 bits.
- El mapa de origen del retoque es aproximado en los métodos A y C, porque mezclan varias fotos. Usar otro resultado como origen no está incluido.

## 🛠️ Desarrollo

```bash
swift test
```

Los textos van en el código, en parejas: `localized("English", "Español")`.

```
Sources/FocusStackKit/    formatos y RAW, alineado, kernels Metal y métodos A, B y C
Sources/focusstack/       línea de comandos
Sources/FocusStackerApp/  app SwiftUI
Tests/                    pruebas con imágenes sintéticas
Resources/Logo.svg        logo; de él sale el icono de la app
scripts/build-app.sh      genera build/Focus Stacker.app (firma ad hoc)
scripts/make-icon.swift   convierte el SVG en los tamaños del icono
```
