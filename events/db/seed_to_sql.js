// Turns seed.json into the one-time SQL that loads the approved events: node seed_to_sql.js > 02_seed.sql
const q = v => v === null || v === undefined ? 'null' : typeof v === 'string' ? `'${v.replace(/'/g, "''")}'` : String(v);
for (const e of JSON.parse(require('fs').readFileSync(__dirname + '/seed.json', 'utf8'))) {
  console.log(`insert into public.portal_events (slug,title,summary,when_text,location,groups,sort_date,tentative,featured,published,source_event) values (${[e.slug, e.title, e.summary, e.when, e.loc].map(q)},array[${e.groups.map(q)}],${q(e.sort)},${e.tentative !== false},${!!e.featured},${!e.hidden},(select id from public.events where title=${q(e.src)}));`);
  for (const [a, b, l, ad, cap, open] of e.sessions || [])
    console.log(`insert into public.portal_sessions (event_id,starts_at,ends_at,label,adults_only,capacity,rsvp_open) select id,${q(a)}::timestamp at time zone 'America/New_York',${q(b)}::timestamp at time zone 'America/New_York',${q(l)},${ad},${q(cap)},${open} from public.portal_events where slug=${q(e.slug)};`);
}
