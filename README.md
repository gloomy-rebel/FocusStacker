<img src="Resources/Logo.svg" width="128" alt="Logo de FocusStacker">

# FocusStacker

Focus stacking en macOS con Swift y Metal, sin librerías de terceros. Combina
varias fotos de una misma escena, cada una enfocada a una distancia distinta, en
una sola imagen nítida. Entrada y salida solo en **PNG**.

Implementa dos métodos inspirados en los A y B de Helicon Focus. Son
implementaciones propias: el algoritmo de Helicon es propietario.

## Requisitos

- macOS 14 o posterior, con una GPU compatible con Metal.
- Swift 6 (Xcode 16 o posterior) para compilar.

## App

```bash
./scripts/build-app.sh
```

```bash
open build/FocusStacker.app
```

1. Abre una carpeta con **Abrir** (*Open*, ⌘O) o arrástrala a la ventana.
2. Elige el método y ajusta radio y suavizado.
3. Pulsa **Procesar** (*Process*).
4. Revisa el resultado (doble clic: píxeles reales; pellizco o ⌘ + rueda: zoom).
5. Guárdalo con **Guardar PNG…** (*Save PNG…*, ⌘S). El método B permite guardar
   además el mapa de profundidad.

### Animación del apilado

Mientras procesa, la app muestra la foto que se está incorporando junto al
**resultado tal como va quedando**, y marca esa foto en la lista. Si la ventana
es estrecha, los dos paneles se colocan uno encima del otro.

- Durante el alineado solo cambia la foto.
- En el método B, la primera pasada enseña en cada píxel la foto más nítida hasta
  el momento; la segunda lo va sustituyendo por la composición final.

La animación añade menos de un segundo con las fotos de prueba y no cambia el
resultado.

El alineado se calcula una vez por carpeta, así que probar otros parámetros es
bastante más rápido.

## Línea de comandos

```bash
swift build -c release
```

```bash
.build/release/focusstack ~/Desktop/focus_stacking_test_images -m a -o output/metodo_a.png
```

```bash
.build/release/focusstack ~/Desktop/focus_stacking_test_images -m b -o output/metodo_b.png --depth-map output/profundidad_b.png
```

| Opción | Efecto | Por defecto |
| --- | --- | --- |
| `-o`, `--output` | PNG de salida (obligatorio) | |
| `-m`, `--method` | `a`: media ponderada; `b`: mapa de profundidad | `a` |
| `-r`, `--radius` | Área en la que se mide la nitidez (1 a 64) | 8 |
| `-s`, `--smoothing` | Suavizado de las transiciones (0 a 32) | 4 |
| `--depth-map` | Guarda el mapa de profundidad (solo método b) | |
| `--no-align` | No alinea las imágenes | |
| `--no-crop` | No recorta al área común | |

## Idiomas

La app y la línea de comandos están en **inglés** y **español**, y siguen el orden
de idiomas preferidos de macOS (Ajustes del Sistema → General → Idioma y región).
Si ninguno de esos idiomas está disponible, se usa inglés. Para probar otro sin
cambiar los ajustes:

```bash
open build/FocusStacker.app --args -AppleLanguages "(es)"
```

## Imágenes de entrada

- Dos o más PNG de 8 o 16 bits, todos con el mismo tamaño y perfil de color.
- La salida conserva la profundidad de bits y el perfil, sin conversiones.
- La transparencia se compone sobre negro.
- Se ordenan por nombre. El método B necesita que ese orden sea el de enfoque.

## Cómo funciona

**Alineado.** Estima escala, rotación, desplazamiento y diferencia de exposición
entre fotos consecutivas, dando más peso a las zonas enfocadas, y lleva todas a
la geometría de la foto central. Después recorta al área que cubren todas.

**Medida de nitidez** (común a los dos métodos). Laplaciano modificado de la
luminancia, promediado en una ventana de `radius` píxeles. Se mide a tamaño
completo, a 1/4 y a 1/16, descontando el ruido estimado, para que las zonas
suaves o lejanas también tengan una señal útil.

**Método A, media ponderada.** Cada píxel es la media de todas las fotos, con un
peso que crece con fuerza según su nitidez relativa a la mejor.

**Método B, mapa de profundidad.** Busca en cada píxel la foto más nítida (con
interpolación entre vecinas), limpia el mapa con una mediana, rellena las zonas
sin detalle a partir de las fiables y compone la imagen a partir de las dos fotos
que indica el mapa. En el mapa exportado, negro es la primera foto y blanco la
última.

En general, A conserva mejor el detalle fino y B mezcla menos fotos en cada
píxel.

## Rendimiento

34 fotos de 6048×4032 (8 bits) en un MacBook con M3 Pro, incluido el alineado:

| Método | Tiempo | Pico de memoria |
| --- | --- | --- |
| A | unos 12 s | 1,8 GB |
| B | unos 16 s | 3,0 GB |

## Limitaciones

- El alineado es global. Con fotos a pulso hay **paralaje**: un objeto cercano se
  mueve respecto al fondo y pueden quedar halos o manchas junto a sus bordes. Con
  las fotos de prueba se ven alrededor del tapón del bote. Con trípode o raíl de
  enfoque mejora mucho.
- No hay retoque manual ni método C (pirámide).

## Desarrollo

```bash
swift test
```

Los textos van en el código, en parejas: `localized("English", "Español")`.

```
Sources/FocusStackKit/    PNG, alineado, kernels Metal y métodos A y B
Sources/focusstack/       línea de comandos
Sources/FocusStackerApp/  app SwiftUI
Tests/                    pruebas con imágenes sintéticas
Resources/Logo.svg        logo; de él sale el icono de la app
scripts/build-app.sh      genera build/FocusStacker.app (firma ad hoc)
scripts/make-icon.swift   convierte el SVG en los tamaños del icono
```
