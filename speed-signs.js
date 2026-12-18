"use strict";
/* Speed-sign / speed-limit locations for the map.
   Source: OpenStreetMap via Overpass — mapped maxspeed signs
   (traffic_sign nodes) plus road sections carrying a maxspeed limit.
   Results are cached on the phone so the same area is not refetched.
   SpeedSigns.fetchNear(lat, lon) -> Promise<[{lat,lon,limit,road,kind}]>
   kind: "sign" = a mapped sign, "road" = limit point on that road. */
var SpeedSigns = (function () {
  var MIRRORS = [
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
    "https://overpass-api.de/api/interpreter",
    "https://overpass.kumi.systems/api/interpreter"
  ];
  var cache = {}; /* "lat,lon" rounded -> {at, signs} */

  function parseLimit(raw) {
    if (!raw) return null;
    var m = String(raw).match(/(\d+)\s*mph/i) || String(raw).match(/^(\d+)$/);
    if (m) return parseInt(m[1], 10);
    var sign = String(raw).match(/maxspeed[:=](\d+)/i);
    return sign ? parseInt(sign[1], 10) : null;
  }

  function query(lat, lon, radiusM) {
    return "[out:json][timeout:20];(" +
      'node(around:' + radiusM + "," + lat + "," + lon + ')["traffic_sign"~"maxspeed"];' +
      'way(around:' + radiusM + "," + lat + "," + lon + ')["highway"]["maxspeed"];' +
      ");out center tags;";
  }

  function tryMirror(i, q) {
    if (i >= MIRRORS.length) return Promise.reject(new Error("no mirror"));
    var ctrl = ("AbortController" in window) ? new AbortController() : null;
    var timer = ctrl ? setTimeout(function () { ctrl.abort(); }, 14000) : null;
    return fetch(MIRRORS[i] + "?data=" + encodeURIComponent(q),
        ctrl ? { signal: ctrl.signal } : undefined)
      .then(function (r) {
        if (timer) clearTimeout(timer);
        if (!r.ok) throw new Error("http " + r.status);
        return r.json();
      })
      .catch(function () {
        if (timer) clearTimeout(timer);
        return tryMirror(i + 1, q);
      });
  }

  function fetchNear(lat, lon) {
    var key = lat.toFixed(2) + "," + lon.toFixed(2);
    var hit = cache[key];
    if (hit && Date.now() - hit.at < 30 * 60 * 1000)
      return Promise.resolve(hit.signs);
    return tryMirror(0, query(lat, lon, 1200)).then(function (data) {
      var signs = [], seen = {};
      (data.elements || []).forEach(function (el) {
        var t = el.tags || {};
        var limit = parseLimit(t.maxspeed) || parseLimit(t.traffic_sign);
        var la = el.lat != null ? el.lat : (el.center && el.center.lat);
        var lo = el.lon != null ? el.lon : (el.center && el.center.lon);
        if (!limit || la == null || lo == null) return;
        var k = la.toFixed(4) + "," + lo.toFixed(4) + "," + limit;
        if (seen[k]) return;
        seen[k] = true;
        signs.push({
          lat: la, lon: lo, limit: limit,
          road: t.name || t.ref || "",
          kind: el.type === "node" ? "sign" : "road"
        });
      });
      cache[key] = { at: Date.now(), signs: signs };
      return signs;
    });
  }

  return { fetchNear: fetchNear };
})();
