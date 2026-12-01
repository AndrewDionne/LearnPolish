# Mazowieckie learning expedition — proof of concept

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
