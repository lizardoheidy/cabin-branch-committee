# Resident events portal

Public page where Cabin Branch residents see the 2027 events and RSVP (Zumba first). Separate from the members-only voting site in the folder above, but it uses the same Supabase project.

- `index.html`: the whole site. The SETTINGS block near the bottom is all that changes when it moves to another address.
- `db/01_portal.sql`: tables and functions. Only adds `portal_*` objects.
- `db/seed.json`: the events. Only the ones Heidy has cleared for residents are visible; those marked `hidden` are not. `node db/seed_to_sql.js > db/02_seed.sql` turns it into the one-time load. After launch, edit events on the Organizer page instead.
- `build_preview.js`: makes a stand-alone preview with sample data that saves nothing.

Organizer access follows the committee site's admin setting. The site sends no email, so there is no waitlist yet.
- `logo.webp`: the official Cabin Branch logo from cabinbranchhoa.com. The page header, menu and footer copy that site.
- A date saved at midnight shows as "time to be announced".
- `art/`: a picture per event. `zumba.webp` and `story-time.webp` are cropped from the committee's Canva flyers; the .svg files were drawn for this page. To give a new event its own picture, add the file and a line in `ART` in index.html.
- `homes.webp`: photo on the sign-in window, the people-free top of a cleanup-day photo on cabinbranchhoa.com.
- `db/03_surveys.sql`: the survey after each event date. Apply it to the database before deploying the page that uses it.
- `db/04_gallery.sql`: the resident photo gallery (tables, functions, private `portal-photos` file bucket and its access rules). `portal_gallery_public()` in it is the switch between "anyone with the link sees approved photos" (now) and "residents only". Apply before deploying.
