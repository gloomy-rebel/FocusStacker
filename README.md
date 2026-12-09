<img src="Resources/Logo.svg" width="128" alt="Logo de Focus Stacker">

# Focus Stacker

Focus stacking en macOS con Swift y Metal, sin librerías de terceros. Combina
varias fotos de una misma escena, cada una enfocada a una distancia distinta, en
una sola imagen nítida. Entrada y salida solo en **PNG**.

Implementa tres métodos inspirados en los A, B y C de Helicon Focus. Son
implementaciones propias: los algoritmos de Helicon son propietarios.

## Requisitos

- macOS 14 o posterior, con una GPU compatible con Metal.
- Swift 6 (Xcode 16 o posterior) para compilar.

## App

```bash
./scripts/build-app.sh
```

```bash
open "build/Focus Stacker.app"
```

1. Abre una carpeta con **Abrir** (*Open*, ⌘O) o arrástrala a la ventana.
2. Elige el método y ajusta radio y suavizado (el método C no usa el radio).
3. Pulsa **Procesar** (*Process*).
4. Revisa el resultado (doble clic: píxeles reales; pellizco o ⌘ + rueda: zoom).
5. Guárdalo con **Guardar PNG…** (*Save PNG…*, ⌘S).

### Animación del apilado

Mientras procesa, la app muestra a un lado la foto que se está incorporando y al
otro la animación elegida en la configuración, y marca esa foto en la lista. Si
la ventana es estrecha, los dos paneles se colocan uno encima del otro. Al
terminar aparece la **imagen final**.

- **Mapa de profundidad** (predeterminada), al estilo de Helicon Focus: negro
  donde aún no se ha encontrado detalle y, donde sí, del gris oscuro (primeras
  fotos) al blanco (últimas). Los tonos se reparten entre las profundidades que
  hay en pantalla, según la superficie que ocupan, para que se distingan aunque
  sean cercanas; por eso las zonas ya encontradas se oscurecen cuando aparecen
  otras posteriores. En A y B, al acabar la primera pasada se ve el mapa
  definitivo, ya relleno y suavizado. C tiene una sola pasada y muestra solo lo
  que se va encontrando.
- **Resultado en curso:** la imagen tal como va quedando. La primera pasada
  enseña la media ponderada (método A) o, en cada píxel, la foto más nítida hasta
  el momento (método B); la segunda lo va sustituyendo por la composición final.
  En A, los halos y manchas del fondo que se vean en la primera pasada
  desaparecen en la segunda. En C se ve directamente la fusión de las fotos
  incorporadas.

Durante el alineado solo cambia la foto. La animación añade, con las fotos de
prueba, menos de un segundo en A y B y unos dos en C, y no cambia el resultado.

El orden y el alineado se calculan una vez por carpeta, así que probar otros
parámetros es bastante más rápido.

## Configuración

Se abre con el botón del engranaje, desde el menú **Focus Stacker** o con ⌘,.

| Ajuste | Opciones | Predeterminado |
| --- | --- | --- |
| Idioma (*Language*) | Del sistema, English, Español | Del sistema |
| Animación al procesar (*Processing animation*) | Mapa de profundidad, resultado en curso | Mapa de profundidad |
| Ordenar las fotos por enfoque (*Sort photos by focus*) | Activado, desactivado | Desactivado |

El idioma cambia al instante, sin perder las fotos ni el resultado. Los menús y
diálogos que pone macOS cambian al reiniciar la app. Los cambios de animación y
de orden se aplican desde el siguiente proceso.

Con **Ordenar las fotos por enfoque** activado, la app averigua el orden antes de
alinear y la lista de fotos pasa a mostrarlo. Desactivado, se usa el orden por
nombre.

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

```bash
.build/release/focusstack ~/Desktop/focus_stacking_test_images -m c -o output/metodo_c.png
```

| Opción | Efecto | Por defecto |
| --- | --- | --- |
| `-o`, `--output` | PNG de salida (obligatorio) | |
| `-m`, `--method` | `a`: media ponderada; `b`: mapa de profundidad; `c`: pirámide | `a` |
| `-r`, `--radius` | Área en la que se mide la nitidez (1 a 64); C no la usa | 8 |
| `-s`, `--smoothing` | Suavizado de las transiciones (0 a 32) | 4 |
| `--depth-map` | Guarda el mapa de profundidad (solo método b) | |
| `--sort-by-focus` | Averigua el orden de enfoque, para fotos desordenadas, y lo escribe | |
| `--no-align` | No alinea las imágenes | |
| `--no-crop` | No recorta al área común | |

## Idiomas

La app y la línea de comandos están en **inglés** y **español**. De forma
predeterminada siguen el orden de idiomas preferidos de macOS (Ajustes del
Sistema → General → Idioma y región); si ninguno está disponible, se usa inglés.

En la app se puede elegir otro en la configuración. Se guarda como el idioma
propio de la app en macOS, así que es el mismo ajuste que aparece en Idioma y
región → Aplicaciones. La línea de comandos sigue siempre al sistema.

## Imágenes de entrada

- Dos o más PNG de 8 o 16 bits, todos con el mismo tamaño y perfil de color.
- La salida conserva la profundidad de bits y el perfil, sin conversiones.
- La transparencia se compone sobre negro.
- Se ordenan por nombre, y ese orden debe ser el de enfoque, salvo que se active
  el orden automático.

## Cómo funciona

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

## Rendimiento

52 fotos de 4032×6048 (8 bits) en un MacBook con M3 Pro, incluido el alineado:

| Método | Tiempo | Pico de memoria |
| --- | --- | --- |
| A | unos 23 s | 3,0 GB |
| B | unos 22 s | 3,0 GB |
| C | unos 16 s | 2,1 GB (2,6 GB con la animación del mapa) |

El orden por enfoque añade unos 4,5 s y en A y B sube el pico a 3,3 GB.

## Limitaciones

- El alineado es global. Con fotos a pulso hay **paralaje**: un objeto cercano se
  mueve respecto al fondo y pueden quedar halos o manchas junto a sus bordes. Con
  trípode o raíl de enfoque mejora mucho.
- El orden por enfoque **puede fallar** con muy poca textura, saltos grandes de
  enfoque o escenas con movimiento. Sus parámetros se ajustaron con la serie de 52
  fotos de prueba, así que con otras conviene revisar la lista resultante.
- El método C puede dar algo más de contraste y brillos que A y B, y deja más
  suaves las zonas desenfocadas. Sus parámetros también se ajustaron con la serie
  de 52 fotos de prueba.
- No hay retoque manual.

## Desarrollo

```bash
swift test
```

Los textos van en el código, en parejas: `localized("English", "Español")`.

```
Sources/FocusStackKit/    PNG, alineado, kernels Metal y métodos A, B y C
Sources/focusstack/       línea de comandos
Sources/FocusStackerApp/  app SwiftUI
Tests/                    pruebas con imágenes sintéticas
Resources/Logo.svg        logo; de él sale el icono de la app
scripts/build-app.sh      genera build/Focus Stacker.app (firma ad hoc)
scripts/make-icon.swift   convierte el SVG en los tamaños del icono
```
