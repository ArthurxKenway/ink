# ink-cloudstream notices

ink-cloudstream is licensed under the **GNU General Public License v3.0 or later** (see `LICENSE`).
Corresponding source: the `bridge/addons/cloudstream` folder of the Ink source tree.

It bundles, unmodified:

| Component | License |
|---|---|
| [Cloudstream](https://github.com/recloudstream/cloudstream) `library-jvm` 4.9.1 | GPL-3.0 |
| [NiceHttp](https://github.com/Blatzar/NiceHttp) | GPL-3.0 |
| [NewPipeExtractor](https://github.com/TeamNewPipe/NewPipeExtractor) | GPL-3.0 |
| OkHttp, Okio, kotlinx.coroutines / serialization / datetime / io / atomicfu, kotlin-reflect, Jackson, ktor-http, cryptography-kotlin, androidx.annotation | Apache-2.0 |
| jsoup, ksoup | MIT |
| Rhino | MPL-2.0 |
| org.json | Public Domain |

`com/lagradost/cloudstream3/plugins/Plugin.kt` was written for ink-cloudstream to match the public
API of Cloudstream's Android-only `Plugin` class; no Cloudstream app code was copied.
