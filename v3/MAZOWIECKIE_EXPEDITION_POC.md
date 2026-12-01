# Mazowieckie learning expedition — proof of concept

Owner approval 2026-12-01: connect the 2-D geographical journey to existing learning milestones instead of XP unlocks. This is a PoC, not final cartography or an approved assignment of towns to later journeys.

- One destination per existing source chapter (8 chapters, 35 activities). Arrive only when the contiguous forward coverage prefix completes that chapter; no minimum score, extra XP, date/streak penalty or new progress ledger. Optional later visits cannot jump over earlier destinations.
- Existing XP expedition remains available in a disclosure; preserve all stored XP, source IDs, learning records, family history and APIs. Do not remove legacy storage.
- Map renders genuine simplified Mazowieckie polygon and approximate geographical town centres, using a local equirectangular projection. Straight dotted links are fictional curriculum connections, not roads. No actual road/forest/river layer yet. Add verified licensed vector layers only after layout review; no raster tracing, invented road network or surveying claim.
- Source: Piotr Patrzyk, Polska GeoJSON, wojewodztwa/wojewodztwa-min.geojson, blob 898b1e263588cb178206125aee4f293a9b6702e0; https://github.com/ppatrzyk/polska-geojson; MIT license included. Town centres rounded to 0.01 degree; approximate placements, not navigational coordinates.
- JSON is the offline native map source; SVG is a neutral editable visual preview. Town assignments provisional, based on fixed chapter order. Native map is tappable with selected destination coverage, current Continue action, future informational states. First review on device before expanded layers, zoom/pan, arrival animation, postcards or other voivodeships.
