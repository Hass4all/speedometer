# Speedometer native iOS app (free SideStore route)

Same dial/limit/camera card as the web version (bundled in `Speedometer/www`),
but GPS runs natively (CoreLocation, background location mode) so camera
warnings ahead within 200 m keep working in the background / screen off:
sound + notification. Foreground dial is fed by native GPS.

Camera data: same 869 TfL cameras (Dec 2019) as web — update `cameras.json`
+ `www/cameras.js` together when fresher data is found.

## Build
GitHub Actions workflow `.github/workflows/build-ios.yml` builds an unsigned
`Speedometer.ipa` on macOS and uploads it as artifact `Speedometer-ipa`
(Actions tab → latest run → Artifacts). SideStore signs it with your free
Apple ID on install.

## Install (one-time computer setup)
1. Install SideStore: https://sidestore.io — follow their guide (needs a
   Mac or Windows PC once for the pairing file, Developer Mode on iPhone).
2. Download `Speedometer.ipa` from GitHub Actions to the iPhone.
3. SideStore → + → pick the IPA → sign in with your own Apple ID (never share it).
4. Open Speedometer → Allow notifications → Location: **Always**
   (Settings → Speedometer → Location → Always if only asked While Using).
5. Refresh in SideStore at least every 7 days (free Apple ID limit) or the
   app stops opening until refreshed. Max 3 sideloaded apps incl. SideStore.
