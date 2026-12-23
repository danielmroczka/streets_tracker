# Adding Countries to Valhalla Routing Tiles

`streets_tracker` uses **Valhalla** (`docker-compose.yml`, port `8002`) for full pedestrian routing (footpaths, forest trails, river embankments, cycleways, and pedestrian bridges) in modes such as **City border (Beta)**.

By default, `docker-compose.yml` configures Poland:

```yaml
tile_urls=${VALHALLA_TILE_URLS:-https://download.geofabrik.de/europe/poland-latest.osm.pbf}
```

---

## Adding Another Country

1. **Find the Geofabrik `.osm.pbf` URL** for the new country (e.g. Czechia, Slovakia, Germany, Austria):
   - https://download.geofabrik.de/
   - Example URL: `https://download.geofabrik.de/europe/czech-republic-latest.osm.pbf`

2. **Set `VALHALLA_TILE_URLS` in `.env`** (space-separated list of all countries you want Valhalla to cover):

   ```env
   VALHALLA_TILE_URLS=https://download.geofabrik.de/europe/poland-latest.osm.pbf https://download.geofabrik.de/europe/czech-republic-latest.osm.pbf
   ```

3. **Remove the old `valhalla_tiles` volume and recreate the container**
   > **Important:** Valhalla sets `use_tiles_ignore_pbf: True` once tiles exist. If you do not remove the old volume, it will jump straight to loading the previous tiles and ignore the updated `VALHALLA_TILE_URLS`.

   ```bash
   cd ~/workspace/streets_tracker
   docker compose stop valhalla && docker compose rm -f valhalla
   docker volume ls | grep valhalla
   docker volume rm <exact_valhalla_volume_name>
   docker compose up -d valhalla
   docker logs -f streets_tracker_valhalla
   ```

4. **Wait for tile build to finish.**
   Look for:
   ```text
   Tile extract successfully loaded with tile count: ...
   ```

5. **Verify coverage for the new country** with `/locate`:

   ```bash
   curl -X POST http://localhost:8002/locate \
     -H "Content-Type: application/json" \
     -d '{"locations":[{"lat":50.0755,"lon":14.4378}],"costing":"pedestrian"}'
   ```

   If `edges` is non-null, Valhalla covers that coordinate.

---

## Automatic Missing-Region Detection

Before calling Valhalla `/route`, `RouteOptimizerService.buildCityBorderRoute` calls `ValhallaMapMatchingService.hasTilesAt(startLat, startLon)`.
- If tiles are missing for that country/region, the backend skips failing `/route` requests, falls back cleanly to the `street_segments` graph, and returns a warning in `OptimalRouteDto.warnings`.
- `RoutePlannerPage` displays that warning in an amber banner above **Completed streets**.

---

## Checking for PBF Updates

To check whether newer Geofabrik `.pbf` files are available for already-downloaded local countries (used for city/street imports):

```bash
curl -X POST http://localhost:8080/api/v1/admin/pbf/check-updates
```
