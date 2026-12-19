# Library favicon

These generated assets are the Library member of the shared Alphane icon family: charcoal tile, ivory clapperboard/play symbol, matching the Home, Remote PC, Downloads, Sniffer and Groomer icons. The family source/build tools live in the media workspace's `branding/` directory.

The theme's `scripts/apply-icons.sh` is installed at `/config/alphane-branding/start-jellyfin.sh`, alongside these assets under `icons/`. Compose invokes the script as the container entrypoint; it updates the current image's web icons, then executes the official `/jellyfin/jellyfin` entrypoint with all original arguments. Branding failure leaves server startup intact. Run the script with `--assets-only` to update the live web assets without restarting Jellyfin.

The hook also sets the initial tab title, application name and web manifest to Alphane. The initial HTML paints a charcoal background until React replaces the splash placeholder. This works before Custom CSS loads. The drawer and logo screensaver use the library icon. Client identifiers, product credits and library metadata stay intact.

To test the installed hook, set `ALPHANE_SERVER` to the server URL and run `npx playwright test tests/startup.spec.mjs --project=desktop --project=phone` from `jellyfin-theme`. The checks hold back JavaScript until the first paint is inspected, then verify that sign-in loads. No credentials are needed. Restore the previous hook and its backed-up web files together for rollback. Removing the Compose entrypoint and recreating the container also reinstates the stock assets, but removes any other extensions installed by the hook.

Browser favicon artwork fills a 60×60 area of its 64×64 canvas, with a half-pixel inset at 16px to preserve strokes. The SVG, ICO and 16/32/48/64px PNGs share these bounds; touch/PWA PNGs use separate padded artwork. The installer updates existing favicon URL queries to revision 2 on repeat runs, so browsers fetch the enlarged icons.
