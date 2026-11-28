import L from "leaflet";
import "leaflet/dist/leaflet.css";
import { useEffect, useRef, useState } from "preact/hooks";
import type { PlaceInput, PlaceView } from "./api";
import { api } from "./api";
import { t } from "./i18n";

const kinds = ["work-site", "customer"] as const;
const kindName: Record<string, string> = { "work-site": "Work site", customer: "Customer", home: "Home", private: "Private" };

/** Map review (SPEC 7.3): the places from the iPhone on OpenStreetMap; move, rename, add.
 *  Only the map tiles are loaded from the network; places and positions are never sent. */
export function MapPane({ version, onChange }: { version: number; onChange: () => void }) {
  const host = useRef<HTMLDivElement>(null);
  const map = useRef<L.Map | null>(null);
  const layer = useRef<L.LayerGroup | null>(null);
  const fitted = useRef(false);
  const [places, setPlaces] = useState<PlaceView[]>([]);
  const [edit, setEdit] = useState<PlaceInput | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    api.places().then(setPlaces);
  }, [version]);

  useEffect(() => {
    if (!host.current || map.current) return;
    const m = L.map(host.current, { doubleClickZoom: false }).setView([52.37, 9.73], 9);
    L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", {
      maxZoom: 19,
      attribution: '© <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>',
    }).addTo(m);
    m.attributionControl.setPrefix(false);
    layer.current = L.layerGroup().addTo(m);
    // Double-click: a new place there.
    m.on("dblclick", (e: L.LeafletMouseEvent) => {
      setEdit({ id: "", name: "", kind: "work-site", lat: e.latlng.lat, lon: e.latlng.lng, radius: 150 });
    });
    map.current = m;
    return () => {
      m.remove();
      map.current = null;
    };
  }, []);

  useEffect(() => {
    const m = map.current, g = layer.current;
    if (!m || !g) return;
    g.clearLayers();
    const located = places.filter((p) => p.lat !== null && p.lon !== null);
    for (const p of located) {
      const at: L.LatLngExpression = [p.lat!, p.lon!];
      L.circle(at, { radius: p.radius ?? 150, color: p.kind === "customer" ? "#d9480f" : "#0e7c75", weight: 1, fillOpacity: 0.12 }).addTo(g);
      const marker = L.marker(at, {
        draggable: true,
        title: p.name,
        icon: L.divIcon({ className: `pin ${p.kind}`, html: `<span>${p.name.slice(0, 1).toUpperCase()}</span>`, iconSize: [26, 26] }),
      }).addTo(g);
      marker.bindTooltip(p.name, { direction: "top", offset: [0, -12] });
      marker.on("click", () => setEdit({ id: p.id, name: p.name, kind: p.kind, lat: p.lat, lon: p.lon, radius: p.radius }));
      marker.on("dragend", () => {
        const ll = marker.getLatLng();
        api.savePlace({ id: p.id, name: p.name, kind: p.kind, lat: ll.lat, lon: ll.lng, radius: p.radius }).then(onChange);
      });
    }
    if (!fitted.current && located.length > 0) {
      m.fitBounds(L.latLngBounds(located.map((p) => [p.lat!, p.lon!] as [number, number])).pad(0.3));
      fitted.current = true;
    }
  }, [places]);

  const save = async () => {
    if (!edit) return;
    try {
      await api.savePlace(edit);
      setEdit(null);
      setError(null);
      onChange();
    } catch (e) {
      setError(String(e));
    }
  };

  return (
    <div class="map-pane">
      <div ref={host} class="map" />
      <aside class="card map-side">
        {edit ? (
          <form onSubmit={(e) => { e.preventDefault(); save(); }}>
            <h3>{edit.id ? t("Place") : t("New place")}</h3>
            <label>{t("Name")}<input value={edit.name} required onInput={(e) => setEdit({ ...edit, name: (e.target as HTMLInputElement).value })} /></label>
            {edit.kind !== "home" && edit.kind !== "private" && (
              <label>{t("Kind")}
                <select value={edit.kind} onChange={(e) => setEdit({ ...edit, kind: (e.target as HTMLSelectElement).value })}>
                  {kinds.map((k) => <option value={k}>{t(kindName[k])}</option>)}
                </select>
              </label>
            )}
            <label>{t("Radius {0} m", edit.radius ?? 150)}
              <input type="range" min={50} max={500} step={10} value={edit.radius ?? 150}
                     onInput={(e) => setEdit({ ...edit, radius: Number((e.target as HTMLInputElement).value) })} />
            </label>
            {error && <p class="error">{error}</p>}
            <div class="row end">
              <button type="button" onClick={() => setEdit(null)}>{t("Cancel")}</button>
              <button type="submit" class="primary">{t("Save")}</button>
            </div>
          </form>
        ) : (
          <>
            <h3>{t("Places")}</h3>
            <ul class="place-list">
              {places.map((p) => (
                <li>
                  <button class="link" disabled={p.lat === null} onClick={() => {
                    if (p.lat !== null && p.lon !== null) map.current?.setView([p.lat, p.lon], 15);
                    setEdit({ id: p.id, name: p.name, kind: p.kind, lat: p.lat, lon: p.lon, radius: p.radius });
                  }}>
                    <strong>{p.name}</strong>
                    <span class="muted small">{t(kindName[p.kind] ?? p.kind)}{p.days > 0 ? ` · ${t("{0} days", p.days)}` : ""}</span>
                  </button>
                  {p.pending && <span class="pill accent">{t("not sent yet")}</span>}
                </li>
              ))}
            </ul>
            <p class="muted small">{t("Drag a pin to move a place, click it to rename. Double-click the map for a new work site. Changes go to the iPhone with the next file.")}</p>
          </>
        )}
      </aside>
    </div>
  );
}
