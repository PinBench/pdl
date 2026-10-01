# PDL — the Part Definition Language

A `.pdl` file describes a circuit part as data: its artwork, its pins, the
properties a user can edit, and how it behaves in a simulation. Parts written
this way need no Dart and no rebuild — drop the file and its SVG into
`packages/pinbench_parts/assets/parts/<id>/` and it appears in the palette.
A part can also take its drawing from a Dart painter instead of an SVG, and
keep everything else as data — see [PAINTER](#painter).

This exists because most parts do not need bespoke drawing code. A sensor, a
module, a passive component: a photograph-accurate body from an SVG, a few
pins, and a line or two of behaviour. The hand-written painters in
`packages/pinbench_parts/lib/painters/` remain for the parts that genuinely animate
— a servo horn sweeping, a breadboard whose holes are hit-tested.

Reference implementation: this package, `pinbench_pdl` — pure Dart, so an editor
extension or a validator can read `.pdl` exactly as the app does. Every rule
below is pinned by its `test/pdl_parser_test.dart`, and by
`pdl_bundled_parts_test.dart` in `pinbench_parts`, which holds the catalog of
shipped parts and draws them.

## The parts shipped this way

| Part | Exercises |
| --- | --- |
| `ldr` — photoresistor | `PHYSICS resistor` driven by a property; a `PAINTER` body and an `ALIAS` |
| `thermistor` — 10k NTC | an exponential curve (`exp`) over two steps of state |
| `slide_switch` — SPST | a boolean property, and `visual.*` driving a shape |
| `cr2032` — coin cell | `PHYSICS voltageSource`; a `PAINTER` body |
| `capacitor_electrolytic` — polarized | `PHYSICS capacitor` driven by a µF property; a `PAINTER` body |
| `diode_1n4148` — switching | `PHYSICS` only — no rules at all; a `PAINTER` body |
| `diode_1n4007` — rectifier, `diode_1n5819` — Schottky | `PHYSICS diode` with each part's own model numbers; one `PAINTER` shared by three parts |
| `pir_sensor` — PIR motion | `LOGIC` — a one-shot needing a clock |
| `tmp36`, `lm35` — analog temperature | `PHYSICS voltageSource` driven by a property, read by `analogRead` |
| `soil_moisture` — capacitive probe | an inverted, offset output range in two steps of state |
| `battery_9v` | `PHYSICS voltageSource`, like the coin cell; a `PAINTER` body |
| `transistor` — seven types, TO-92 and TO-220 | `CONFIGURATION` — one part picked by its Type: `PHYSICS npn`/`pnp`/`nmos`/`pmos`/`npnDarlington`, power MOSFETs with their own `vto` and `kp` |
| `slide_switch_spdt` — SPDT | `PHYSICS spdt` thrown by an `enum` property; a `PAINTER` that slides its lever to match |
| `seven_segment` — common cathode | `PHYSICS ledArray` of eight dies and two tied cathode pins; `LOGIC` into `STATE` per segment; a `PAINTER` that lights each |
| `ir_receiver` — VS1838B | `PHYSICS resistor` only — its internal pull-up; the IR Remote part's presses arrive on OUT as timed NEC codes, played in by the engine |
| `rgb_led` — common cathode | `PHYSICS rgbLed`, the `led_array` `LOGIC` reading a current per pin into `STATE`, and a `PAINTER` that lights up from that state |
| `bh1750` — light, I²C | `LOGIC` serving a pointer-less register bank; opcodes tracked in `STATE` |
| `mpu6050` — accelerometer + gyro, I²C | `LOGIC` serving registers the sketch configures; an address set by wiring AD0 |
| `ds1307` — real-time clock, I²C | `LOGIC` keeping time on the simulated clock; an `enum` property |
| `aht20` — temperature + humidity, I²C | `LOGIC` with no `STATE` at all: a reading republished every frame |

## A complete example

This is the part shipped at `assets/parts/ldr/ldr.pdl`. Everything about how
it behaves is here; the only Dart it leans on is its drawing, the `ldr`
painter.

```pdl
# LDR (photoresistor) — resistance falls as light rises.

PART "LDR"
ALIAS "Photoresistor"
ID ldr
CATEGORY sensors
DESCRIPTION "Light-dependent resistor"

SIZE 56px 52px
PAINTER ldr

PINS
  # id  x      y      role     label
  a     20px   52px   passive  "A"
  b     36px   52px   passive  "B"

PROPERTIES
  darkResistance  number  1000000  unit:"Ω"  label:"Dark resistance"
  lightResistance number  1000     unit:"Ω"  label:"Resistance at full light"
  illumination    number  50       unit:"%"  label:"Light on the sensor"

STATE
  level  decimal  0

BEHAVIOR
  state.level        = clamp(prop.illumination, 0, 100) / 100
  physics.resistance = max(prop.darkResistance - state.level * (prop.darkResistance - prop.lightResistance), prop.lightResistance)

PHYSICS resistor
  n1 = a
  n2 = b
```

## File shape

Line-oriented. A line is either a **directive** (unindented, ALL-CAPS) or a
**row inside a section** (indented). Blank lines are ignored.

Comments run from `#` or `//` to end of line — except that `#` immediately
followed by hex digits is a colour literal, so `color:#ff0000` is not a
comment.

### Lengths

Anywhere a coordinate or size is expected:

| Written | Means |
| --- | --- |
| `12.7mm` | millimetres, converted at parse time |
| `20px` | canvas pixels |
| `20` | canvas pixels |

Millimetres are the honest unit for a physical object, and the canvas has a
real scale: **16 px ≡ 2.54 mm**, one breadboard hole pitch. Prefer `mm` for
body sizes so the part is drawn the size the real thing is.

## Directives

| Directive | Required | Meaning |
| --- | --- | --- |
| `PART "<name>"` | yes | Display name. Also the `.cdl` type token. |
| `ID <id>` | yes | Stable key. **Permanent** — see below. |
| `SIZE <w> <h>` | yes | Footprint. |
| `SVG "<path>"` | yes¹ | Artwork, relative to this file. |
| `PAINTER <name>` | yes¹ | Draws the body with a registered Dart painter — see [PAINTER](#painter). |
| `ALIAS "<name>"` | no | Another name the part answers to. Repeatable. |
| `CATEGORY <name>` | no | Palette group (`sensors`, `basic`, `actuators`, …). |
| `DESCRIPTION "<text>"` | no | Palette tooltip. |
| `ORIGIN <x> <y>` | no | Part origin inside the footprint. Defaults to the centre. |
| `LOGIC <name>` | no | Names a Dart behaviour — see [LOGIC](#logic). |
| `CONFIGURATION <property> "<option>"` | no | Starts one configuration of a part with several — see [CONFIGURATION](#configuration). |

¹ One of `SVG`, `PAINTER` or a `VISUALS` section. A part with none draws
nothing and is rejected; `SVG` and `PAINTER` together are rejected too, since
both would draw the body.

`ALIAS` is for renames. The palette search matches an alias, and so does a
`.cdl` type token, so a file saved under the old name still loads — and is
written back under the new one. The LDR shipped as `Photoresistor`.

> **`ID` is permanent.** It is stored as `definitionId` on every placed
> component in every saved `.cdl`. Changing it orphans them all. The name can
> change freely; the id cannot.

## CONFIGURATION

One part in several configurations, picked by a property — the way one LED is
any colour and one resistor any value, except that each configuration may
differ in everything: size, pins, drawing, physics. The bundled `transistor`
is NPN, PNP, a MOSFET or a TO-220 power part by its Type:

```
PART "Transistor"
ID transistor
CATEGORY basic

PROPERTIES
  type  enum  "NPN (2N3904)"  options:"NPN (2N3904),N-MOSFET (2N7000)"  label:"Type"

CONFIGURATION type "NPN (2N3904)"
ID transistor_npn
ALIAS "2N3904"
SIZE 40px 72px
PAINTER transistor_npn
PINS
  collector 4px   68px  passive  "C"
  base      20px  68px  passive  "B"
  emitter   36px  68px  passive  "E"
PHYSICS npn
  c = collector
  b = base
  e = emitter

CONFIGURATION type "N-MOSFET (2N7000)"
ID transistor_nmos
…
```

Everything before the first `CONFIGURATION` is shared. Each block runs to the
next, and is read as the shared lines followed by its own: it adds pins,
properties, rules and parameters to what is shared, and its single-value
directives — `SIZE`, `PAINTER`, `DESCRIPTION` — take the place of shared ones.

- The property must be an `enum` declared in the shared part, with a
  `CONFIGURATION` for every option and none for anything else.
- Every configuration needs an **`ID` of its own**: it is what a placed part
  saves, and is as permanent as any other. The shared `ID` names the part as a
  whole.
- The palette lists the part once, as the configuration for the property's
  default, and finds it by any configuration's `ALIAS`.

Changing the property on the canvas swaps the placed part for that
configuration. Each wire moves to the pin with the same id, or else to the pin
in the same place in the new `PHYSICS` mapping — so listing every
configuration's nodes in the same order (`c`, `b`, `e` and `d`, `g`, `s`) is
what turns a collector into a drain. A wire whose pin has no counterpart is
removed, and one undo brings the part and its wires back.

## PINS

```
PINS
  <id>  <x>  <y>  [role]  ["label"]
```

Role is one of `input`/`in`, `output`/`out`, `passive`, `power`/`vcc`,
`ground`/`gnd`. Anything else warns and falls back to bidirectional. The label
is what the properties panel and tooltips show; it defaults to the id.

### Pins must sit on the connection lattice

**Both coordinates must be ≡ 4 mod 16 pixels.** This is not a style rule. Every
connection point in the app — breadboard hole, component leg, Arduino pin —
lives on that lattice, and it is what makes a leg drop into a hole and a wire
between two parts come out straight.

A pin off the lattice produces a part that looks perfect and cannot be wired to
anything. So it is a parse error, and the message names the nearest valid
coordinate:

```
error (line 12): pin "a" at (10.0, 4.0)px is off the connection lattice
(each axis must be ≡4.0 mod 16.0). Nearest valid: (4.0, 4.0)px — a pin off
the lattice cannot seat in a breadboard hole.
```

Valid x/y values are therefore `4, 20, 36, 52, 68, …`. Note that `12.7mm`
(5 pitches) is a lattice-friendly width; arbitrary millimetre sizes are fine
for the *body*, but pins should be placed in `px` on the lattice.

## PROPERTIES

Per-instance settings, edited by the user, **persisted with the saved
circuit**.

```
PROPERTIES
  <id>  <type>  <default>  [label:"…"]  [unit:"…"]  [options:"a,b,c"]
```

Types: `number`, `string`, `boolean` (`bool`), `color` (`colour`), `enum`.
An `enum` requires `options:` and its default must be one of them.

## STATE

Runtime values, **recreated from their initial value every time a simulation
starts**.

```
STATE
  <id>  <type>  <initial>  [visible:true]
```

Types: `boolean` (`bool`), `integer` (`int`), `decimal` (`number`), `string`.

> **Properties vs state** is the distinction most worth getting right. A
> property is configuration and survives across runs (an I2C address, a
> resistance rating). State is what a run *measures* (a voltage, whether
> something is lit). Putting a measured value in `PROPERTIES` makes it persist
> into the saved file, which is almost never intended.

State persists between *frames* within a run by round-tripping through the
placed component's property map, so `state.ticks = state.ticks + 1` counts up.

## BEHAVIOR

```
BEHAVIOR
  <scope>.<key> = <expression>
```

Scopes:

| Scope | Writes to |
| --- | --- |
| `state.<id>` | a declared `STATE` variable |
| `physics.<param>` | the SPICE element's value (see [PHYSICS](#physics)) |
| `visual.<shape id>` | the colour of a `VISUALS` shape with that `id:` |

Rules run **in file order, every frame**, and each `state.*` write is visible
to the rules after it. That is what lets a part read as two clear steps rather
than one dense expression — and it means reordering rules can change results.

Writing to a `state.*` id that no `STATE` section declares is a parse error.

### The expression language

Deliberately small, and deliberately **total**: no loops, no user-defined
functions, no assignment inside an expression, no way to reach past the values
handed in. These evaluate every frame, for every placed component, inside the
simulation isolate — the one place where an infinite loop is unrecoverable.
Anything needing real control flow wants `LOGIC` instead.

**Values** — numbers, `"strings"`, `#rgb`/`#rrggbb`/`#aarrggbb` colours,
`true`, `false`.

**Reading** — `state.x`, `prop.x`, or a bare `x` (state first, then
properties).

**Operators**, loosest to tightest: `? :` · `||` · `&&` · `==` `!=` ·
`<` `<=` `>` `>=` · `+` `-` · `*` `/` `%` · unary `-` `!`

**Functions**

| Function | Notes |
| --- | --- |
| `analog(pin)` | solved voltage on a pin, by bare id |
| `digital(pin[, threshold])` | threshold defaults to 2.5 V |
| `map(v, inLo, inHi, outLo, outHi)` | the Arduino idiom |
| `clamp(v, lo, hi)`, `min`, `max`, `abs` | |
| `floor`, `ceil`, `round`, `sqrt`, `pow` | |
| `exp(x)`, `ln(x)` | sensor curves; `ln` is guarded against 0 and negatives |
| `lerp(a, b, t)` | interpolates colours as well as numbers |

**Total-ness, in practice.** These are not sloppiness; they are what keeps a
bad expression from taking down a frame:

- `x / 0` is `0`, not infinity. These numbers feed SPICE and pixel geometry,
  and one NaN poisons a whole frame.
- Unknown names, unknown functions and unconnected pins are `0`.
- `&&` and `||` short-circuit, so a guard actually guards.
- `+` concatenates if either side is a string: `"T=" + state.temp`.

Malformed *syntax*, by contrast, is a parse error with the offset marked — a
bad rule stops the part loading rather than surfacing as a wrong number later.

## VISUALS

Vector shapes drawn **over** the body, whether that is an SVG or a
`PAINTER`. Use these only for what changes; a static body belongs in the
artwork.

```
VISUALS
  LINE   <x1> <y1> <x2> <y2>   [attrs]
  CIRCLE <cx> <cy> <r>         [attrs]
  RECT   <x> <y> <w> <h>       [attrs] [radius:<n>]
  TEXT   <x> <y> text:"<expr>" [attrs] [size:<n>]
```

Attributes: `id:` (so `visual.<id>` can drive it), `color:`, `width:`
(stroke), `filled:true`, plus `radius:` on `RECT` and `size:` on `TEXT`.

**Quoting decides how `color:` and `text:` are read.** Unquoted is a PDL
expression; quoted is a literal string:

```
TEXT 4px 4px text:state.reading      # draws the value
TEXT 4px 4px text:"Reading"          # draws the word
```

Both are evaluated with the same context as `BEHAVIOR`, so a shape can follow
state directly:

```
VISUALS
  CIRCLE 32px 32px 10px filled:true id:lamp color:lerp(#202020,#ff3020,state.level)
  TEXT   8px 40px text:"lux=" + state.level size:9
```

An attribute value cannot contain spaces unless it is quoted, because
attributes are single tokens — so a multi-term expression needs quoting:
`color:"lerp(#000, #fff, state.x)"`.

## PAINTER

A body can be drawn by Dart instead of an SVG, while the part stays a `.pdl`:

```
PAINTER ldr
```

The name is looked up in `PartPainterRegistry` in `pinbench_parts`, which maps
it to a painter. That painter draws only the body: it is scaled onto `SIZE`,
`VISUALS` still draw over it, and its pins, properties, behaviour and physics
are all this file's. Only the drawing is code.

This is the shape to reach for when the artwork comes from a design tool as
vector paths rather than as an SVG file. `battery_9v`, `cr2032`,
`capacitor_electrolytic`, the diodes, `ir_receiver`, `ldr`, `rgb_led` and the transistors were drawn
in Figma, one layer per colour, and converted to Flutter paths with the
Flutter Da Vinci plugin; their painters (`battery_9v_painter.dart`,
`cr2032_painter.dart`, `electrolytic_capacitor_painter.dart`,
`axial_diode_painter.dart`, `ldr_painter.dart`, `rgb_led_painter.dart`,
`transistor_painter.dart`, `to220_painter.dart`) are those paths, drawn through
the `PathArtPainter` mixin. A painter also receives the placed part's
properties and state, so it can draw what changes too: `rgb_led` mixes its
glow from the `red`, `green` and `blue` state its logic writes. One painter can serve several parts: the TO-92
transistors share a body and register a `transistor_<kind>` name each, and the
TO-220 parts a `to220_<kind>`.
The part itself is still the `.pdl` beside them.

A painter whose body is smaller than `SIZE` reports it through `bodyRect`, so
the part is hit on the body and not across its whole bounds. An unregistered
name is not fatal — the part loads and draws its `VISUALS` — and the
bundled-parts test fails on it.

Use `PAINTER` for a static body. A part whose look is the simulation — a
servo horn, a display's pixels — is still better as a built-in part with a
hand-written painter.

## PHYSICS

How the part participates in the analog solve.

```
PHYSICS <type>
  n1 = <pin id>
  n2 = <pin id>
  <param> = <number>
```

A line whose value is a number sets a static parameter; anything else maps a
SPICE node name to a pin id. Mapping to an undeclared pin is a parse error.

| `<type>` | Element | Parameter | Alterable at runtime |
| --- | --- | --- | --- |
| `resistor` | `R_…` | `resistance` | yes |
| `voltageSource` (`vsource`) | `V_…` | `voltage` | yes |
| `capacitor` | `C_…` | `capacitance` | yes |
| `diode` | `D_…` | model parameters (`is`, `n`) | no |
| `currentSource` (`isource`) | — | — | not yet built |
| `npn`, `pnp` | `Q_…` | model parameters | no |
| `nmos`, `pmos` | `M_…` | model parameters | no |
| `npnDarlington`, `pnpDarlington` | two `Q_…` | model parameters, `r1`, `r2` | no |
| `rgbLed` | three `D_…` | — | no |
| `spdt` | two `R_…` | `position` (0 = `a`, 1 = `b`) | yes |
| `ledArray` | one `D_…` per mapped die | model parameters (`is`, `n`) | no |

A matching `physics.<param>` rule overrides the static parameter and is pushed
into ngspice each frame via `alter`, the same mechanism the Arduino's pin
sources use. That avoids rebuilding the circuit, which would reset every node
voltage mid-run.

### Transistors

A transistor maps three nodes: `c`, `b`, `e` for a bipolar one, `d`, `g`, `s`
for a MOSFET, whose body is tied to its source. Its numeric parameters are the
SPICE `.model` parameters, applied over the engine's defaults — a 2N3904 for
`npn`, a 2N3906 for `pnp`, and level-1 MOSFETs near a 2N7000 and its
P-channel counterpart:

```
PHYSICS npn
  c = collector
  b = base
  e = emitter
  bf = 300      # a higher-gain part than the default
```

A Darlington pair maps the same three nodes as one bipolar transistor and is
built as two, the first driving the second's base, with a resistor across each
base-emitter junction as in a TIP120: `r1` (8 kΩ) across the driver, `r2`
(120 Ω) across the output. Its other parameters apply to both transistors.

An `rgbLed` maps each colour's anode — `r`, `g`, `b` — and the shared cathode
`k`. The red die drops about 2 V at 20 mA, green and blue about 3 V, and each
is measured like a single LED, so a `LOGIC` reads a colour's current with
`context.spice.pinCurrent('<its anode pin>')`. The bundled part uses the
`led_array` logic below, which turns those into `state.red`, `state.green`
and `state.blue`, and its painter reads them to light the lens.

An `ledArray` generalises that to any number of dies on one cathode: each
role but `k` maps a die's anode — a 7-segment display maps `a` to `g` and
`dp` — and a second cathode pin maps `k2`, tied to `k` inside the part as it
is in the real one. The `led_array` logic writes each die's brightness into
`STATE` under its pin's id.

A power MOSFET is the same `nmos`/`pmos` element with bigger numbers: the
transistor's `power_nmos` and `power_pmos` configurations declare `vto` and
`kp` near an IRLZ44N and an IRF9540N rather than adding a type.

The solve is an operating point, so only DC parameters matter (`is`, `bf`,
`br`, `vaf`, … and `vto`, `kp`, `lambda`). A MOSFET's gate is tied to its
source through 1 GΩ so that a gate left unwired is off rather than an
unsolvable floating node.

## LOGIC

Some parts cannot be a rule. `BEHAVIOR` is total by design — no loops, no
memory beyond declared state, no clock — so a one-shot that holds an output
for two seconds, a protocol state machine, or a table with interpolation needs
Dart.

```
LOGIC one_shot
```

Everything else about the part stays data: artwork, pins, properties, state
declarations. Only the behaviour is code. The logic runs **after** any
`BEHAVIOR` rules, on the same values, so a part can declare the easy half and
override the hard one.

### Not only for `.pdl` parts

A logic belongs to a *part*, not to this file format. A built-in part with a
hand-written painter declares one on its `PartModel` instead:

```dart
PartModel(
  name: PartNames.servoMotor,
  size: ServoMotorPainter.componentSize,
  logic: 'servo',
  painterBuilder: ...,
)
```

That split is the point: how a part is *drawn* and how it *behaves* are
different questions. A servo horn sweeping and an LED's glow need painter code
no artwork can express, and that says nothing about whether their behaviour
should be hard-coded into the simulation engine. It should not — `led`,
`servo` and `buzzer` are all registered logics, and the engine no longer knows
what any of them is.

Resolution is by part **type**, in this order: the `PartModel`'s own field,
then the `.pdl` definition's `LOGIC` line, then the catalog entry for that
part name (`PartRegistry.logicFor`). The last step matters — a `PartModel`
built by hand rather than cloned from the catalog carries no logic field, and
behaviour belongs to "an LED" rather than to one particular LED object.

### The function

A logic is a function, not a class, and that is deliberate: it is registered
once by name, so a field on a class would be shared by *every* placed instance
of the part and two sensors on one canvas would trample each other. Per
component memory belongs in `context.state`.

It receives a `PartLogicContext`:

| Member | |
| --- | --- |
| `state` | mutable — declared `STATE`, carried between frames |
| `properties` | read-only |
| `physics` | mutable — the SPICE element's parameters |
| `elapsed` | **simulated** time since the run started; paused time does not count |
| `analog(port)`, `digital(port)` | solved voltage on one of **this part's own ports**, by port id |
| `pins` | the emulated board — see below |
| `spice` | the analog solve — see below |
| `i2c` | the board's I²C bus — see below |
| `number(id)`, `flag(id)` | property reads with the same coercion the expressions use |
| `definition` | the `.pdl` definition, or **null** for a part that has none |

Note the two different things called "pin": `analog('anode')` reads *this
part's* port by name, while `pins.duty(9)` reads *Arduino pin 9*. Use
`pins.connectedTo` to get from one to the other.

#### `context.pins` — the emulated board

| | |
| --- | --- |
| `connectedTo(port)` | the Arduino pin this part's port reaches, or null |
| `boardPortFor(port)` | the same reach, under the board's own name for it — `'9'`, `'A4'`, `'5V'` |
| `duty(pin)` | PWM duty 0..1, what `analogWrite` last set |
| `pulseUs(pin)` | last HIGH pulse width in µs; **asking starts the measurement** |
| `frequencyOn(pin)` | detected frequency in Hz, or null; **asking points the detector here** |
| `isHigh(pin)` | whether the sketch drives it HIGH |

Deliberately narrow: a logic may ask about its own ports and read what the
emulator is doing there. It cannot enumerate the circuit, reach other
components, or *drive* the board — a peripheral that could write the Arduino's
pins would be modelling the sketch rather than itself.

`pulseUs` and `frequencyOn` register lazily because the emulator only measures
what it is told to, and a part asking is the only evidence anyone needs it.
The first answer after a fresh request is therefore 0/null, which callers must
handle anyway — a servo holds its pose until a real pulse arrives. Only one
pin is frequency-detected at a time, so with two sounding parts the last to
ask wins.

`connectedTo` answers in the form a *signal* wants and can only name numbered
pins; the analog and power headers are not pins in that sense.
`boardPortFor` names any of them, which is what a part on a bus needs — being
on I²C means being on `A4` and `A5` specifically.

#### `context.i2c` — the board's I²C bus

| | |
| --- | --- |
| `drain(address)` | every transaction sent to `address` since the last call, oldest first; **asking claims the address** |
| `serve(address, size:, pointerBytes:)` | makes `address` answer the sketch's reads from a bank of `size` registers (default 256, pointer 1 byte); claims the address too |
| `setRegisters(address, offset, bytes)` | publishes `bytes` into those registers from `offset`, wrapping at the end |

A bus is a different shape from everything else here. A pin has a *level* a
part can sample whenever it likes; a bus has *traffic*, and traffic missed is
traffic gone — the frame loop runs the CPU for a whole frame before any part
looks, and a screen refresh is a thousand bytes. So this hands over a queue
rather than a reading, and hands it over exactly once.

Claiming is what makes the bus acknowledge an address, so an I²C scanner
sketch finds the devices on the canvas and nothing else. Traffic sent *before*
anyone claims is still kept, because a sketch initialises its display inside
`setup()` — before any logic has run.

**Answering reads.** A read has to be answered the moment the sketch clocks
it, in the middle of the CPU's frame, and a logic only runs between frames. So
a part that talks back does what real I²C devices do: it `serve`s registers
and keeps them current with `setRegisters`, and the bus answers from them. The
sketch writes a register pointer (the first `pointerBytes` bytes of a write,
most significant first), then reads, and the pointer advances after every
byte — which is how `Wire.requestFrom` fetches a six-byte accelerometer sample
in one go. Bytes the sketch writes after the pointer are stored, so a register
reads back what the sketch put there, as setting an RTC's clock expects; and
those writes still arrive through `drain`, so the part can react to them.
`pointerBytes: 0` is for devices with nothing to select (a PCF8574), whose
every read starts at register 0. Serving the same shape again every frame
keeps the registers; a reading refreshed each frame is at most 16 ms old. An
address nothing serves reads `0xFF`, like a pulled-up, undriven bus.

```dart
void mpu6050(PartLogicContext context) {
  const address = 0x68;
  context.i2c.serve(address);                          // MPU6050: 1-byte pointer
  context.i2c.setRegisters(address, 0x75, [0x68]);     // WHO_AM_I
  context.i2c.setRegisters(address, 0x3B, sample());   // accelerometer, 6 bytes
  for (final write in context.i2c.drain(address)) {
    // [0x6B, 0x00] wakes it up, [0x1C, range] sets the range…
  }
}
```

Narrow like the rest: a part listens at and serves its own address. It cannot
see another device's traffic, and it never drives the bus — the sketch is
always the one clocking bytes. Only the ATmega328P's hardware
TWI is emulated, which is `A4`/`A5`; a sketch bit-banging I²C on other pins is
not modelled.

#### `context.spice` — the analog solve

| | |
| --- | --- |
| `isActive` | false for a purely digital circuit, where `current()` reads 0 |
| `current()` | amps through this part's element |

`current()` is only meaningful for parts the netlist gave a measuring source —
diodes today. Everything else reads 0, which is also what an unsolved circuit
reads, so no caller needs a special case for either.

### Registration

An unregistered name is **not** fatal: the part still draws and still runs its
`BEHAVIOR`, and the missing logic is reported once. Losing the Dart half
quietly is bad; losing the whole part is worse.

Built-ins live in `package:pinbench_parts/logic/built_in_part_logic.dart`, beside
the catalog that names them — so the package can check its own claims, and a
`logic:` naming something unregistered fails a test rather than producing a
part that draws perfectly and silently never behaves.

Registration is lazy rather than done at startup, because the simulation runs
in its own isolate and statics do not cross isolates — anything registered in
`main()` would not exist where the frame loop runs.

What stays in the app is the *adapters*: `EnginePinApi` and `EngineSpiceApi`
implement `PartPinApi`/`PartSpiceApi` against the AVR emulator and ngspice.
Interface in the package, implementation in the app — so a consumer of
`pinbench_parts` gets parts that behave, without the package knowing what an
emulator is.

| Built-in | |
| --- | --- |
| `one_shot` | retriggerable hold — reads `triggered`, `holdSeconds`, `outputVoltage`; drives `physics.voltage`. See `assets/parts/pir_sensor/` |
| `servo` | horn angle from the pulse width on its `signal` port |
| `led` | lit from element current, brightness from the driving pin's duty |
| `buzzer` | sounding and pitch from the frequency detected on its `plus` port |
| `ssd1306` | an OLED display's registers and 1 KB of graphics RAM, decoded from the I²C traffic sent to its `I2C Address` |
| `bh1750`, `mpu6050`, `ds1307`, `aht20` | I²C sensors, in `i2c_sensors.dart`. Each answers only when its `vcc`/`gnd` reach the board's supply and ground and its `sda`/`scl` reach `A4`/`A5`; see `assets/parts/<id>/` |

`led`, `servo`, `buzzer` and `ssd1306` have no `.pdl` file — they are built-in parts with hand-written
painters that declare `logic:` on their `PartModel`. They are what this
mechanism replaced a per-part frame updater in the engine with.

## Assets

A part is a directory: `assets/parts/<id>/<id>.pdl` plus its SVG, if it draws
with one. Add the
directory to `packages/pinbench_parts/pubspec.yaml` under `flutter: assets:`.

A relative `SVG "foo.svg"` resolves next to the `.pdl` that named it, so a part
can be moved wholesale without editing it.

Flutter namespaces a package's assets, so at runtime these appear as
`packages/pinbench_parts/assets/parts/<id>/…`. One wrinkle worth knowing: the asset
manifest lists them **bare** inside `pinbench_parts`' own tests and **namespaced**
in the app, so `PartRegistry` accepts both spellings.

## Diagnostics

Parsing returns every problem with a line number rather than logging and
carrying on. `PartRegistry.diagnostics` keeps them, and
`pdl_bundled_parts_test.dart` asserts that every part shipped in the package
loads with **zero** diagnostics — errors and warnings alike.

Errors reject the definition: missing `PART`/`ID`/`SIZE`, nothing to draw, a
pin off the lattice, a duplicate pin id, an unknown directive, a malformed
expression, a `state.*` write to undeclared state, a `PHYSICS` map to an
undeclared pin, an `enum` default outside its own options.

Warnings load the part anyway: no pins at all, an unknown pin role, an unknown
`PHYSICS` type.

## Limits

Honest about what is not there yet:

- **One protocol, and only from Dart.** `context.i2c` gives a `LOGIC` the I²C
  traffic addressed to it and a register bank to answer reads from; SPI, UART,
  1-Wire, radio and IR have no equivalent, and no protocol is expressible as
  `BEHAVIOR` rules. A device whose reply depends on the exact moment it is
  read, rather than on registers, can only be approximated.
- **A logic cannot drive the board.** It reads its own ports and the pins they
  reach; it cannot write them. Modelling a part that pulls a line low needs a
  capability that does not exist.
- **No framebuffer in the artwork.** A `.pdl` body is an SVG with `visual.*`
  bindings, so a part whose face is 8192 individually addressed pixels needs a
  hand-written painter — see the OLED display, which is data-driven in
  behaviour and Dart in artwork.
- **`currentSource` parses but builds no SPICE element.**
- **One alterable value per part.** `alter` sets an element's principal value,
  so a part maps to exactly one SPICE element.

## Adding a part

1. `mkdir packages/pinbench_parts/assets/parts/<id>/`
2. Draw the body as an SVG. Its viewBox is scaled onto `SIZE`, so the units
   inside it do not matter — only the aspect. Or, for vector art exported as
   paths, register a painter and name it with [`PAINTER`](#painter).
3. Write `<id>.pdl`. Put pins on the lattice (`4, 20, 36, …`).
4. Declare the directory in `packages/pinbench_parts/pubspec.yaml`.
5. `cd packages/pinbench_parts && flutter test` — the bundled-parts test will tell
   you about anything wrong, by line.
