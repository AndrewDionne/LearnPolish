# Mazowieckie learning expedition — proof of concept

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
