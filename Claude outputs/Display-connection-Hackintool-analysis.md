# Tipo de conexión de pantallas: análisis de Hackintool frente a About This Hack

Referencia: repo [benbaker76/Hackintool](https://github.com/benbaker76/Hackintool), commit `b098570` (14 de noviembre de 2026, versión en Swift).
Ficheros relevantes de Hackintool:

- `Hackintool/Sources/Hardware/Display.swift`: enumeración de pantallas desde `IODisplay`.
- `Hackintool/Sources/Features/Displays/DisplayConnection.swift`: decide el tipo de conexión.
- `Hackintool/Sources/Features/Framebuffer/FramebufferLayout.swift`: enum `ConnectorType`.

Código de ATH comparado: `About This Hack/HardwareCollector.swift` (`getDisplayConnections()`, `framebufferDisplays()`, `connectionFromConnectorType()`, `connectionFromEDID()`).

---

## Cómo lo resuelve Hackintool

1. Parte de cada servicio `IODisplay` (`AppleDisplay` / `AppleBacklightDisplay`). Para cada uno busca su `IOFramebuffer` antecesor y la GPU (`IOPCIDevice`).
2. Obtiene el vendor, el product y el serial con `IODisplayCreateInfoDictionary`. Después los cruza con `CGDisplayVendorNumber`, `CGDisplayModelNumber` y `CGDisplaySerialNumber`.
3. Decide el tipo según la GPU:
   - **Intel (IGPU):** saca el tipo de la tabla de conectores del kext del framebuffer instalado, según el `platform-id`, con los parches `framebuffer-conX-*` de la IGPU ya aplicados. Lo indexa por `port-number`.
   - **AMD:** lee `connector-type` subiendo desde el framebuffer hasta la GPU.
   - **Resto:** usa el EDID (la interfaz de vídeo de EDID 1.4 y, si no está, el bloque HDMI en la extensión CEA‑861).

## Diferencias con ATH, ordenadas por impacto probable

### 1. AMD: `connector-type` está en el nodo padre (alto impacto, fácil)

En AMD el `IOFramebuffer` (`AMDFramebufferVIB`) cuelga de `ATY,AMD,RadeonFramebuffer@N`. Ese nodo padre es el que lleva `connector-type` y `port-number`. Hackintool busca en el framebuffer y en sus antecesores hasta la GPU:

```swift
let ports = [framebuffer] + framebuffer.ancestors().prefix { $0.registryID != gpu.registryID }
let connectorType = ports.lazy.compactMap { $0.uint32("connector-type") }.first
```

ATH solo lee `connector-type` en el propio `IOFramebuffer` (`IORegistryEntryCreateCFProperty(framebuffer, …, 0)`). En AMD lo más probable es que devuelva `nil`. Después cae al EDID y, con EDID 1.3, se queda vacío.

**Posible cambio:** si `connector-type` no está en el framebuffer, subir con `IORegistryEntryGetParentEntry(_, kIOServicePlane, …)` hasta encontrar la propiedad o llegar a un `IOPCIDevice`. Otra opción es usar `IORegistryEntrySearchCFProperty` con `kIORegistryIterateRecursively | kIORegistryIterateParents`.

### 2. EDID: falta mirar la extensión CEA‑861 (alto impacto, fácil)

La mayoría de los monitores HDMI usan EDID 1.3, así que no tienen el campo de interfaz de EDID 1.4. Hackintool recorre los bloques de extensión y, si encuentra un *HDMI Vendor Specific Data Block* (OUI `00‑0C‑03`), devuelve HDMI. ATH solo mira el bloque base.

Adaptación al estilo de ATH (se añadiría al final de `connectionFromEDID`, antes del `return nil`):

```swift
// CEA-861 extension blocks: an HDMI VSDB (IEEE OUI 00-0C-03) means HDMI.
var block = 128
while block + 128 <= bytes.count {
    if bytes[block] == 0x02 {
        // Data blocks run from byte 4 up to the detailed timings at byte 2's offset.
        let end = block + min(Int(bytes[block + 2]), 127)
        var offset = block + 4
        while offset < end {
            let tag = bytes[offset] >> 5
            let length = Int(bytes[offset] & 0x1F)
            if tag == 3, length >= 3, offset + 3 < end,
               bytes[offset + 1] == 0x03, bytes[offset + 2] == 0x0C, bytes[offset + 3] == 0x00 {
                return "hdmi"
            }
            offset += 1 + length
        }
    }
    block += 128
}
```

Nota: el `switch` de EDID 1.4 tiene un `return nil` en el `default`. Habría que cambiarlo por `break` para que llegue a este bucle.

### 3. Intel IGPU: el tipo sale de la tabla del framebuffer (impacto medio, coste alto)

Según Hackintool, solo AMD publica `connector-type` en el IORegistry. Para Intel hace lo siguiente:

1. Lee el `platform-id` y carga la tabla de conectores del kext `AppleIntel…Framebuffer` instalado.
2. Le aplica los parches de device properties de la IGPU (`framebuffer-conX-type`, etc.).
3. Asocia cada conector con su `port-number`: el panel interno es el 0 y los demás son índice + 4, o índice + 3 en Sandy e Ivy Bridge (como `AppleIntelFramebufferController::MapFBToPort`).

Portarlo entero implica traer el parser de tablas por generación de Hackintool.

**Versión ligera posible:** leer `framebuffer-conN-index` y `framebuffer-conN-type` de las propiedades de la IGPU (el nodo `IOPCIDevice` de `GFX0`/`IGPU`, inyectadas por OpenCore). Después se cruzan con el `port-number` del `AppleIntelFramebuffer@N` de cada pantalla. Solo cubre los conectores que el usuario ha parcheado, que con HDMI en un Hackintosh suele ser lo habitual.

### 4. Emparejamiento entre system_profiler y el framebuffer (impacto medio)

ATH empareja cada bloque de `system_profiler` con un framebuffer por nombre o serial en texto (descriptores EDID `0xFC`/`0xFF`). Puede fallar cuando:

- el nombre de `system_profiler` es distinto o está localizado,
- el monitor no tiene descriptor de serial `0xFF`,
- hay dos monitores iguales.

Hackintool usa IDs numéricos: vendor y product del EDID o de `IODisplayCreateInfoDictionary`, cruzados con `CGDisplayVendorNumber` y `CGDisplayModelNumber`. Una opción para ATH es emparejar por vendor y product ID. Se pueden sacar de los bytes 8‑11 del EDID y compararlos con los de `system_profiler -json` o con `CGDirectDisplayID`.

### 5. Valor de S‑Video (bajo impacto)

En `connectionFromConnectorType`, ATH usa `0x080` para S‑Video. En Hackintool y WhateverGreen es `0x8`. Valores de referencia:

| Valor | Tipo |
|---|---|
| `0x2` | LVDS (panel interno) |
| `0x4` | DVI digital |
| `0x8` | S‑Video |
| `0x10` | VGA |
| `0x400` | DisplayPort |
| `0x800` | HDMI |
| `0x2000` | DVI analógico |

### Qué no aporta Hackintool

No detecta la conexión de pantallas externas en Apple Silicon (DCP / `IOMobileFramebuffer`). Para eso no sirve de referencia. En ATH la pantalla integrada en Apple Silicon ya funciona.

---

## Diagnóstico con los probadores

Pide a cada probador que no vea el tipo de conexión:

1. Modelo de GPU (Intel IGPU, AMD o NVIDIA) y versión de macOS.
2. Cómo está conectado el monitor (HDMI, DP, DVI, adaptador…).
3. La salida de este comando:

```sh
ioreg -lw0 -r -c IOFramebuffer | grep -E '"connector-type"|"port-number"|IOFramebuffer|AMDFramebuffer|AppleIntelFramebuffer'
```

4. Opcional, para comprobar la versión del EDID y si tiene extensión:

```sh
ioreg -lw0 -r -c IODisplayConnect | grep IODisplayEDID
```

(El byte 19 del EDID es la revisión, `03` = 1.3 y `04` = 1.4. Si el EDID mide más de 128 bytes, tiene extensión.)

### Cómo interpretar las respuestas

| Síntoma | Causa probable | Punto |
|---|---|---|
| AMD, `connector-type` aparece en `ATY,AMD,RadeonFramebuffer@N` pero no en el framebuffer | ATH no sube al nodo padre | 1 |
| Monitor HDMI con EDID 1.3 de 256 bytes y sin `connector-type` | Falta el análisis de la extensión CEA‑861 | 2 |
| Intel IGPU sin `connector-type` en el IORegistry | Hace falta la tabla del framebuffer o los parches `framebuffer-conN-type` | 3 |
| `connector-type` y EDID correctos, pero la tarjeta sigue vacía | Falla el emparejamiento con system_profiler | 4 |

### Plantilla para anotar las respuestas

| Usuario | GPU | macOS | Conexión real | ¿Qué muestra ATH? | `connector-type` (nodo) | EDID (ver. / bytes) | Punto |
|---|---|---|---|---|---|---|---|
| | | | | | | | |
| | | | | | | | |
| | | | | | | | |

---

## Orden recomendado

1. **Punto 1 (AMD, subir a nodos padre)** y **punto 2 (extensión CEA‑861)**: son baratos y deberían cubrir buena parte de los casos.
2. **Punto 5**: corrección trivial.
3. **Punto 4**: si los probadores muestran que `connector-type` y el EDID están bien pero la tarjeta sigue vacía.
4. **Punto 3**: si quedan casos Intel IGPU sin resolver. Empezar por la versión ligera con `framebuffer-conN-type`.
