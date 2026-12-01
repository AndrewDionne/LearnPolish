# Mazowieckie learning expedition — proof of concept

## CONTROLLING OWNER CLARIFICATION — 2026-12-01 — Warsaw destination density

**Resume from the reviewed M08 atlas, not a new map concept.** Owner reattached the exact full-region/local review and original Calque concept. The owner likes the existing cartography. Their earlier request for more colour specifically means a denser coloured urban footprint for Warszawa: the current gold highlight reads as scattered individual parcels, whereas a major city should read as a coherent, dense population centre. The owner did NOT request teal future towns, violet branches, a new semantic palette or a route redesign. Keep charcoal boundary, muted road network, grey vegetation/water, quiet settlement base, blue covered, yellow next, grey ahead. Keep the 35-stop route and eight optional branches provisional until the next separate route-planning review.

**Exact visual baseline:** M08 commit `fc49316aa054fc30f79e5038d3bbe9bb82cc1724`; illustrative covered prefix 12/35, Piaseczno reached, Warszawa next, source-based (not a native screenshot). Reference attachment names and SHA-256 identities (attachment bytes are not yet stored in this repo):
- `mazowieckie_atlas_local(2).png` (720×640): `da1dc07e5192ed0a28c58e7105d86d36edf9033f2f263a8aeaeb94df8af17bc9`
- `mazowieckie_atlas_review(2).png` (1540×1030): `ab1a82d76d00f4a20c0793011a85fdecd4bed5f8dd765fecb4eb3de8fbffc9b9`
- `map of mazowieckie.cqd` (original concept): `abf336578f6fd359fbcb542ea6e3541bb17a60532d05f8754bbc63c3e92d5f82`

**Correction:** M09A `5121055` was an assistant misinterpretation, not an approved change. Reverted exactly to M08 map-rendering blob `c2820ccb8832830dd5c9d3bd9e211de92c1854ac` in [`a7c2b38`](https://github.com/AndrewDionne/LearnPolish/commit/a7c2b387c08e1565148f0df344513a022bcb78c6). Prior M09 palette and UI execution plan below are superseded; route table remains a provisional inventory, not an owner-approved route plan. No curriculum or progression changes.

**Actual technical cause:** existing atlas settlement layer uses generalized OSM residential/industrial/commercial/retail land-use polygons with minimum area 1.0 projected unit² and simplification tolerance 0.5. Association includes only 166 of 3,687 regional settlement polygons for Warsaw, within 32 projected units of its centre and nearest-town allocation. The highlighted fragments have fine dark outlines; the dataset is not a continuous urban fabric or municipal boundary. Increasing saturation or assigning more semantic colours does not resolve this. Next scope: make Warsaw's existing coloured footprint visually denser through bounded cartographic generalization; retain source geometry, avoid false administrative outlines, preserve water/forest and the underlying roads. Compare same local and full-region view at prefix 12 against the owner reference. If source coverage is insufficient, investigate denser authentic built-up geometry rather than manufacturing a city outline. No unrelated map/gameplay work. Then plan routes in a distinct checkpoint, maintaining GitHub as durable continuity.

**M09 corrected density candidate committed:** [`efe0080`](https://github.com/AndrewDionne/LearnPolish/commit/efe0080a935b3b67fc93647cbe4fbac45011a1ed) changes only `NativeExpeditionDetailPaths.drawFootprint` for Warszawa: same-state ink on existing polygon contours (1.6 projected units maximum stroke, capped at 3 screen points), removes the tiny dark parcel outlines there, and retains exact original polygon fill. This is limited visual exaggeration, not additional surveyed built-up land or a municipal outline; small neighbouring gaps can become coloured. No new geometry, palette, other towns, map assignments or routes. This is a candidate requiring source-based before/after comparison at 12/35, then native verification; do not claim owner acceptance or that the density is sufficient. If the result is still sparse, test authentic higher-density settlement coverage. Route planning remains next after the visual review.

**M09B — durable atlas comparisons prepared:** [local side-by-side SVG](cartography/reviews/mazowieckie-warszawa-density-m09.svg) (commit `585d3ec`) and [regional side-by-side SVG](cartography/reviews/mazowieckie-region-density-m09.svg) (commit `72aa64c`). Both use the verified M08 geometry, original 166 Warsaw polygons, identical before/after projection and illustrative 12/35 prefix. The local viewport is reconstructed from the supplied image (300,428,300,267 projected units; 720×640 screen; 2.4× scale), not a pixel-identical recreation. The full-region review omits subpixel passive areas and local roads only in the review SVG, not the native app. Same blue/yellow/grey, original routes. Grid sample at 0.25 projected units in 70×70 window centred on Warsaw: original interior 351.75 square units; original contour stroke ignored; 1.6-unit stroke (0.8 each side) gives approximately 1235.81 square units of visible ink, or +251%; exact polygon interior area 351.73. At local review scale the existing screen cap reduces the stroke to 1.25 units; the +251% number is not the local preview measurement. This is a geometric ink estimate, not real built-up area. Source data unchanged. The SVGs are review candidates, not a physical screenshot or independent visual acceptance. Attachment SHA-256 values above rechecked against owner-provided files. Next: review the same-state visual candidates; route planning can proceed independently without changing the map's cartographic style or silently accepting the density candidate.

**M10A — authored route legs implemented, not remapped:** native source [`7c7613c`](https://github.com/AndrewDionne/LearnPolish/commit/7c7613cc2a52d1ac87944877de5e70bac5d3c7ca) and tests [`448313b`](https://github.com/AndrewDionne/LearnPolish/commit/448313b935bf483d1fa0220d7e174b72b10e45d2). The map derives eight chapter legs from the existing 35 source-ordered stops, displays the current leg on Home and groups the Expedition itinerary by chapter, with its terminal town and genuine covered/total count. Leg completion is a read-only projection of the existing forward cursor, not a new ledger or pass gate. Tests cover each of 36 prefixes including empty/all-covered, exact 35 IDs, 8 milestones, source chapter sizes [3,5,5,7,4,4,4,3], 12/35 Warsaw review state, and unchanged XP. Test code added; native compile/XCTest execution not yet certified. No geographic assignments, route geometry, map palette, curriculum, optional eligibility or pronunciation changes. Next route-planning review: examine all 35 main links plus eight branches in the actual regional atlas; treat current town assignments as provisional until reviewed.

---

## M09 — destination colour and authored route planning (2026-12-01)

Owner reviewed and likes the M08 atlas; requests more destination colour and route planning. Retain all verified geometry, quiet monochrome background, settlement silhouettes and no-cartoon direction. Supersede the prior *grey future* palette only: main stops use rich blue visited, gold next, muted teal future (deeper teal for future chapter-end milestones); available optional branches use restrained violet. Locked optional settlements remain ordinary atlas land use. Colour denotes itinerary state, not language mastery. Routes use solid visited blue, dark-cased active gold, dashed quiet teal future, and dotted violet side branches. Do not colour general land use or introduce GPS routing. The colour choice is a reversible implementation proposal for physical review.

**M09A implemented** [`5121055`](https://github.com/AndrewDionne/LearnPolish/commit/51210552659063e4a11a573cdc74e97f3a71810f) on PR #169; predecessor exact M08 `fc49316aa054fc30f79e5038d3bbe9bb82cc1724`. All 35 main footprints and eligible side branches receive semantic tint; fallback point and a small active centre remain legible. The map draws future legs before visited and active legs. Existing coverage, optional review eligibility, source IDs, 43-town footprint mapping, ODbL attribution and no-account/local-first behavior are unchanged. Native build and real-phone visual acceptance remain outstanding.

### M09B — first regional route, source-ordered

Treat the eight existing chapters as authored travel legs, with the following itinerary. A major destination is a formative mixed-review opportunity, not a hard pass gate. Advance in original source order and bring earlier material forward adaptively; a side trip is optional, returns to the main itinerary and never changes the forward cursor. Existing curriculum is the source of truth: `v3/content/journey1-unified-v1.json`; destination associations are provisional in `v3/content/expedition/mazowieckie-map.json`.

| Leg | Main itinerary (last is milestone) | Learning focus |
| --- | --- | --- |
| 1 | Szydłowiec → Skaryszew → Radom | First words |
| 2 | Iłża → Lipsko → Zwoleń → Pionki → Kozienice | Polish sound contrasts |
| 3 | Warka → Grójec → Góra Kalwaria → Piaseczno → Warszawa | Everyday vocabulary and numbers |
| 4 | Pruszków → Grodzisk Mazowiecki → Żyrardów → Mszczonów → Błonie → Sochaczew → Płock | First sentences and grammar |
| 5 | Sierpc → Raciąż → Płońsk → Ciechanów | Understand and respond |
| 6 | Mława → Przasnysz → Maków Mazowiecki → Ostrołęka | Everyday Polish 1 |
| 7 | Różan → Wyszków → Łochów → Węgrów | Everyday Polish 2 |
| 8 | Sokołów Podlaski → Mordy → Siedlce | Practical conversations and regional completion |

| Optional town | Accessible after | Existing skill |
| --- | --- | --- |
| Przytyk | Radom | Listening |
| Jedlnia-Letnisko | Pionki | Pronunciation |
| Tarczyn | Grójec | Vocabulary |
| Ożarów Mazowiecki | Pruszków | Reading |
| Zakroczym | Błonie | Written recall |
| Pułtusk | Maków Mazowiecki | Listening |
| Brok | Łochów | Spoken recall |
| Łosice | Mordy | Reading |

**Geometric audit at M08:** 35 stops, 34 successive edges, 8 chapter milestones, 8 optional branches, 43 unique town names. Using the bundled projected points, main polyline length is 3189.918 map-coordinate units. Exhaustively permuting only non-milestone, non-anchor towns within each chapter while fixing the start, every milestone and every optional anchor finds just a Żyrardów/Mszczonów swap (3174.533 units, 0.48% reduction). This is a constrained coordinate calculation, not road distance, not a global optimum, and does not justify churn in the approved provisional route. Retain existing associations for this tranche. The longer Sochaczew–Płock and Maków Mazowiecki–Ostrołęka connections are deliberate curriculum links, not driving directions. Review geographical layout at full-region and local scale before any broader remapping.

**Next execution:** expose the eight authored legs and milestone labels in the existing map/itinerary; audit route visibility and optional review access at start, mid-chapter, milestone, all-covered, large text and dark mode. Keep underlying map assignments and source journal unchanged. Then review actual iPhone appearance before any additional region work. Journey 2 is not a complete source-backed curriculum; no next-region unlock or invented lessons. Continue cumulative native certification at a coherent map integration boundary.

---

## Visual refinement — owner approved 2026-12-01

Preserve the simple 35-stop main path, eight optional branches, and one-journey-per-region rule. Simplifying the gameplay does not require a cartoon map. Reuse the already prepared real ODbL geographical data as a **passive monochrome atlas**: strong charcoal boundary, dark generalized built-up polygons, grey woodland/water and fine muted roads. Overlay blue completed and yellow next settlement shapes and thin learning connections. No route finding, new GIS expansion, location service, map tile service or new gameplay. Town colours refer to the curriculum, not municipal boundaries or mastery.

Recovered run 46715904789, job 142887749380, artifact 15524991675 (mazowieckie-detail-261101): actual 2,454,844-byte JSON, SHA-256 678e8bbbe8d166c0b6868a7764253036e2ef172a0b13d0749d0ce36bec1e2c95; source archive SHA-256 c61f68a7e4e2b8cab356407b40935e1d02f416df0bc70b166b2cd5f8e61e72e1. 8,022 road lines, 5,241 woodland polygons, 3,687 built-up polygons, 866 waterway lines, 1,207 water polygons; 170,967 coordinate pairs. Downloaded and independently matched receipt/hash. Derived ODbL asset and attribution kept separate from app and curriculum. Generalized land-use polygons are not exact urban or administrative boundaries; associate existing polygons to the nearest authored town centre within a bounded local radius, without inventing contours. One centre (Łochów) lacks a suitable polygon in the current selection and retains a small marker. Reviewed source-based full/local preview at illustrative prefix 12; not a native screenshot. No new physical build until the refined atlas is bundled, verified and visually reviewed.

## Controlling owner decision — 2026-12-01: simplified map-first learning expedition

The owner sketch supersedes the earlier eight-chapter/eight-town map, green route palette, passport-first extras, and detailed GIS expansion. One voivodeship corresponds to one complete learning journey. Every original main-path practice set is a real population centre; larger centres denote chapter-end mixed review/milestone destinations, including a final regional milestone. Use a mostly linear itinerary and optional short side branches from already accessible nodes. Branches may reinforce familiar material or offer existing optional sound/scenario exercises; they must not introduce unmet prerequisites, require extra XP, move the canonical cursor backward, or prevent advancement. Do not equate coverage or recorded speech with mastery. Milestone tests are formative and use existing objective evidence; no mandatory numerical pass gate or fabricated acoustic score.

- **Home is the local map**, centred around last reached/current destination and next destination, nearby optional branches, and a single Continue action. Full-region overview/zoom out and tap targets are the same map, not a separate progress system.
- **Blue completed; yellow next; muted grey future.** Fill population-centre silhouettes where genuine vector geometry is available. Until then use small town symbols and larger milestone symbols, explicitly schematic. Routes represent curriculum links, not driving directions. Retain monochrome quiet base map; no new detailed road/forest/urban GIS work in this tranche. Defer passport, postcards, animations and additional layers.
- **Coverage derives from the existing forward cursor** and source journal. Preserve every source ID, legacy XP/region history, learner identity and family data. Optional branches are not part of the denominator. One map per journey; completing the entire authored Journey 1 completes Mazowieckie. Show national overview and only transition to the next region when the next complete source-backed journey is available. Do not manufacture content, bypass prerequisites, infer mastery or promise a next region before its curriculum is ready.
- **PoC implementation sequence:** M01 durable pivot and pause heavy GIS; M02 explicit source-keyed 35-stop linear map with chapter milestones; M03 shared local/full map on Home and Expedition, visible blue/yellow/grey, simple interaction; M04 safe optional branches from introduced material, real navigation and nonblocking milestone review; M05 regional completion and next-journey availability, exact native certification and owner physical review. Keep map assignments provisional and adjustable without migrations. Do not expand cartographic datasets until owner reviews the learning loop.

---

## Historical implementation (superseded where inconsistent)

Owner approval 2026-12-01: connect the 2-D geographical journey to existing learning milestones instead of XP unlocks. This is a PoC, not final cartography or an approved assignment of towns to later journeys.

- One destination per existing source chapter (8 chapters, 35 activities). Arrive only when the contiguous forward coverage prefix completes that chapter; no minimum score, extra XP, date/streak penalty or new progress ledger. Optional later visits cannot jump over earlier destinations.
- Existing XP expedition remains available in a disclosure; preserve all stored XP, source IDs, learning records, family history and APIs. Do not remove legacy storage.
- Map renders genuine simplified Mazowieckie polygon and approximate geographical town centres, using a local equirectangular projection. Straight dotted links are fictional curriculum connections, not roads. No actual road/forest/river layer yet. Add verified licensed vector layers only after layout review; no raster tracing, invented road network or surveying claim.
- Source: Piotr Patrzyk, Polska GeoJSON, wojewodztwa/wojewodztwa-min.geojson, blob 898b1e263588cb178206125aee4f293a9b6702e0; https://github.com/ppatrzyk/polska-geojson; MIT license included. Town centres rounded to 0.01 degree; approximate placements, not navigational coordinates.
- JSON is the offline native map source; SVG is a neutral editable visual preview. Town assignments provisional, based on fixed chapter order. Native map is tappable with selected destination coverage, current Continue action, future informational states. First review on device before expanded layers, zoom/pan, arrival animation, postcards or other voivodeships.

## Cartographic layer checkpoint

Natural Earth public-domain data (https://www.naturalearthdata.com/about/terms-of-use/): 50m river centerlines blob 6f9d88ea3498448c7f29f458ce42a771a36bd6be; 10m European lakes blob ecb923f35e1997c406f75211ffbb61cbd5f12ab0; 50m simplified populated places blob 3fad8f0038ba95c7758800f3f3c148418e7c76d1. Derived using the same equirectangular projection as the boundary, bounding-box selection and regional clip at rendering time. 1 river lines, 1 lake polygons and 1 background settlements. Scale is coarse and illustrative; no local road/forest network is claimed. Road and woodland layers need a finer licensed source. Map markers and coverage unaffected.

## Interactive viewport

Fit-region view, explicit zoom controls up to 4×, bounded drag-to-pan only when zoomed, fixed-size selectable town markers and reduced-motion-aware zoom. Selected/current destination is the zoom focus. Active leg uses gold proportional to contiguous activity coverage; completed legs remain green. Accessible itinerary is a compact alternative to tapping crowded markers; it does not change progression or award XP.

## Detailed regional data preparation

Use the dated Geofabrik public Mazowieckie free shapefile archive (2026-11-01). A separate read-only CI workflow prepares major and tertiary roads, woodland, residential/industrial/commercial areas, rivers/canals and water polygons. Geometry is clipped, generalized, grouped by display layer and bounded to 8 MB. Derived database is licensed separately under ODbL with attribution; the original MIT boundary and existing application source remain separate. No large network download in a normal iOS build. Derived artifact and receipt must be inspected before inclusion in the native map; until then the Natural Earth fallback remains truthful. Source https://download.geofabrik.de/europe/poland/mazowieckie/index.html.

## Detailed-layer rendering contract

The optional reviewed ODbL map is copied into offline assets only if `v3/content/expedition/mazowieckie-detail.json` exists. Native loading validates schema, fixed source identity, dimensions, bounded finite geometry and all display classes. Decode once off the UI thread, prepare one vector path per class, draw using the existing viewport transform. Woodland, built-up areas, water and hairline roads remain visually subordinate to destination markers and gold/green learning route. A missing or malformed optional layer falls back to the simple map; no runtime download. Attribution changes to OSM only when the detailed layer is actually loaded. A synthetic contract test does not imply the GIS job has succeeded.

## Home and passport integration

The existing Home Continue card shows the current geographical destination and number of arrived destinations, plus a small Map shortcut; the normal Continue action and existing adaptive route remain unchanged. The Expedition passport is a derived display of visited destinations, with no fabricated timestamps, purchases, separate progress ledger or XP. The Library overview uses the same contiguous forward coverage label; individual optional chapter visits retain their genuine source progress. Cache the small base map at catalog load, independently of optional detailed map decode.

Regional preparation is scoped to the exact changed importer on PR synchronization or explicit dispatch; ordinary UI commits must not repeat the ~0.5 GB download. A small synthetic shapefile ZIP exercises real GDAL/Shapely import, clipping and feature class handling before source download. Synthetic geometry is never app data.

## Simplified implementation checkpoint (M02–M05)

The 35-stop provisional south-to-north/east itinerary uses original source IDs and eight larger chapter-ending towns. Home and Expedition share a local/full-region map; the only travel completion signal is the existing contiguous curriculum prefix. Blue/yellow/grey symbols are illustrative, not population-area silhouettes. Eight optional branches are anchored to reached main stops and use familiar material through the real review engine; milestone reviews are formative, not pass gates. The same journal records ordinary review outcomes; branch-specific visitation badges are deferred rather than inferred from unrelated attempts. No separate progression ledger or XP unlocks. Passport and detailed map rendering are out of the active experience. The national overview marks Mazowieckie current/completed and all other voivodeships future; the existing Journey 2 source has only two middle-stage placements, not a complete next journey, so no artificial next-region unlock or new curriculum. Legacy XP map remains accessible in a collapsed section. Physical review of the revised learning loop and exact native verification remain required.

## M08 immutable data integrated

Actual artifact staging run 46744518100/job142990407003 passed: archive digest verified, exact source JSON SHA verified, 43-town grouping reproduced using pinned Shapely 2.1.1, 452 assigned polygons, one fallback. Staging data commit `4a6744f63d68fd79e899aa9ebd58836df98160b9`. Integrated the two exact Git blobs into the application candidate: `115c601a7331ea38f5b416786bdde2d265b41b5f` (2,454,844 bytes) and `f9aca181b97893f10f8ac6f2b39141b9cc0c0d66` (2,853 bytes). Native asset preparation now requires the reviewed files; no runtime network or build-time source download. The one-time write-capable staging workflow is removed from the candidate after success; its historic commit and staging branch remain as provenance. No additional GIS work. Native certification and physical performance/appearance review remain outstanding.
