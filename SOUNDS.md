# Sounds and licences

Every sound in Composr is synthesised by the code in this repository. **No audio samples are included or downloaded.**

| Source | Used for | Licence |
|---|---|---|
| `SynthInstrument.swift`, `Wavetables.swift` | Pads, leads, plucks, basses, strings, brass, winds, choirs, organs, textures | Own code |
| `FMInstrument.swift` | Electric pianos, bells, FM basses | Own code |
| `ModalInstrument.swift` | Pianos, mallets, bells, bowls, timpani | Own code |
| `StringInstrument.swift` | Guitars, basses, harp, harpsichord, clavinet, world strings, pizzicato | Own code |
| `Drums.swift` | All 21 drum kits | Own code |
| `Effects.swift` | All 23 effects | Own code |
| `SamplerInstrument` | Only audio the user records or imports | The user's |

Preset names describe a type of sound ("909", "808", "Juno") and imply no affiliation. The reverb, filter, loudness and pitch
methods are standard published techniques (feedback delay networks, TPT state-variable filters, ITU-R BS.1770, YIN, PSOLA, WSOLA) implemented from scratch.
