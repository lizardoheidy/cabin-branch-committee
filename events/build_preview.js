// Builds a stand-alone preview with example data that saves nothing: node build_preview.js out.html
const fs = require('fs'), seed = fs.readFileSync(__dirname + '/db/seed.json', 'utf8');
const uri = n => `data:image/${n.endsWith('svg') ? 'svg+xml' : 'webp'};base64,` + fs.readFileSync(`${__dirname}/${n}`, 'base64');
const mock = `<script>{
const seed = ${seed.replace(/</g, '\\u003c')};
const east = t => { const d = t.replace(' ', 'T'), g = new Date(d + ':00Z'), o = new Date(g.toLocaleString('en-US',{timeZone:'America/New_York'})) - new Date(g.toLocaleString('en-US',{timeZone:'UTC'})); return new Date(g - o).toISOString(); };
let n = 0, me = null, users = []; const id = p => p + (++n), going = {};
const evs = seed.map(e => ({id:id('e'), slug:e.slug, title:e.title, summary:e.summary, when_text:e.when, location:e.loc, groups:e.groups, sort_date:e.sort, tentative:e.tentative !== false, featured:!!e.featured, published:!e.hidden,
  sessions:(e.sessions || []).map(([a,b,label,adults_only,capacity,rsvp_open]) => ({id:id('s'), starts_at:east(a), ends_at:b && east(b), label, adults_only, capacity, rsvp_open, max_party:10, cancelled:false}))}));
// a pretend past event, so the survey can be tried
const old = {id:id('s'), starts_at:new Date(Date.now() - 6 * 864e5).toISOString(), ends_at:new Date(Date.now() - 6 * 864e5 + 72e5).toISOString(), label:'', adults_only:false, capacity:null, rsvp_open:false, max_party:10, cancelled:false};
evs.push({id:id('e'), slug:'sample', title:'Sample past event', summary:'Only here so you can try the survey.', when_text:'Last week', location:'Cabin Branch Clubhouse', groups:['everyone'], sort_date:old.starts_at.slice(0,10), tentative:false, featured:false, published:true, sessions:[old]});
const polls = [[true,5,'','yes','Sample comment: more music next time.'],[true,4,'','yes',''],[true,4,'','maybe',''],[false,null,'I didn’t know about it','yes','Sample comment: please post it earlier.'],[false,null,'The date or time didn’t work','maybe','']].map(([attended,rating,reason,again,comment]) => ({session_id:old.id, attended, rating, reason, again, comment}));
const short = n => { const w = n.trim().split(/\\s+/); return w[0] + (w[1] ? ' ' + w.at(-1)[0].toUpperCase() + '.' : ''); };
const files = ${JSON.stringify(Object.fromEntries(['story-time.webp','cleanup-days.svg','spring-yard-sale.svg','community-event.svg'].map(n => [n.replace(/\..*/, ''), uri('art/' + n)])))}, pics = [['story-time','Sample photo: reading on the lawn','approved'],['cleanup-days','Sample photo: spring cleanup','approved'],['spring-yard-sale','Sample photo: yard sale finds','approved'],['community-event','Sample photo: waiting for your OK','waiting']].map(([k, caption, status], i) => ({id:'pic' + i, path:k, owner:'sample@example.com', by:'Sample N.', caption, status, created_at:new Date(Date.now() - (i + 2) * 864e5).toISOString(), fans:Array(3 - i).fill('x'), comments:i ? [] : [{id:'c0', by:'Sample N.', body:'Sample comment: what a lovely evening!', created_at:new Date(Date.now() - 864e5).toISOString()}]}));
const ses = i => evs.flatMap(e => e.sessions).find(s => s.id === i);
const names = [['Sample Neighbor One','101 Example Street',2,0],['Sample Neighbor Two','102 Example Street',1,0],['Sample Neighbor Three','103 Example Street',3,0]];
evs[0].sessions.forEach((s,i) => going[s.id] = names.slice(0, 3 - i % 3).map(([name,address,adults]) => ({name, address, email:'sample@example.com', adults, kids:s.adults_only ? 0 : 2})));
const used = i => (going[i] || []).reduce((t,r) => t + r.adults + r.kids, 0), fail = m => { throw new Error(m); };
const copy = v => JSON.parse(JSON.stringify(v));
window.PORTAL_PREVIEW = {
  list: async () => copy(evs.map(e => ({...e, sessions:e.sessions.map(s => ({...s, spots_left:s.capacity ? Math.max(0, s.capacity - used(s.id)) : null})).sort((a,b) => a.starts_at < b.starts_at ? -1 : 1)})).sort((a,b) => a.sort_date < b.sort_date ? -1 : 1)),
  me: async () => me && copy({...me, organizer:true, rsvps:Object.entries(going).flatMap(([session_id, l]) => l.filter(r => r.email === me.email).map(r => ({session_id, adults:r.adults, kids:r.kids})))}),
  register: async (email, full_name, address) => { if (!/^\\d+\\s+\\S*[a-z]/i.test(address.trim())) fail('Please enter your street address, starting with the house number.'); if (users.some(u => u.email === email)) fail('EMAIL_IN_USE'); users.push({email, full_name, address}); },
  signIn: async email => { me = users.find(u => u.email === email) || fail('In this preview, use “I’m new here” first. Any details work.'); },
  signOut: async () => { me = null; }, password: async () => {},
  rsvp: async (i, adults, kids) => { const l = (going[i] ||= []), s = ses(i), o = l.find(r => r.email === me.email); if (s.capacity && used(i) - (o ? o.adults + o.kids : 0) + adults + kids > s.capacity) fail('Not enough spots left.'); if (o) Object.assign(o, {adults, kids}); else l.push({name:me.full_name, address:me.address, email:me.email, adults, kids}); },
  cancel: async i => { going[i] = going[i].filter(r => r.email !== me.email); },
  mySurveys: async () => copy(polls.filter(p => p.by === me.email)),
  saveSurvey: async p => { const o = polls.find(x => x.by === me.email && x.session_id === p.session_id); o ? Object.assign(o, p) : polls.push({...p, by:me.email}); },
  surveys: async i => copy(polls.filter(p => p.session_id === i)),
  gallery: async () => ({locked:false, photos:copy(pics.filter(p => p.status === 'approved' || me && p.status === 'waiting').map(p => ({...p, by:me ? p.by : null, mine:!!me && p.owner === me.email, liked:!!me && p.fans.includes(me.email), likes:p.fans.length, comments:me ? p.comments.map(c => ({...c, mine:c.owner === me.email})) : []})))}),
  photoUrls: async names => Object.fromEntries(names.map(n => [n, files[n.replace(/(-s)?\.jpg$/, '')]])),
  addPhoto: async (big, small, p) => { const i = id('p'); files[i] = await new Promise(ok => { const r = new FileReader(); r.onload = () => ok(r.result); r.readAsDataURL(big); }); pics.unshift({id:i, path:i, owner:me.email, by:short(me.full_name), caption:p.caption, event:evs.find(e => e.id === p.event_id)?.title, status:'waiting', created_at:new Date().toISOString(), fans:[], comments:[]}); },
  like: async (i, on) => { const p = pics.find(p => p.id === i); p.fans = p.fans.filter(x => x !== me.email); if (on) p.fans.push(me.email); },
  comment: async (i, body) => { pics.find(p => p.id === i).comments.push({id:id('c'), by:short(me.full_name), owner:me.email, body, created_at:new Date().toISOString()}); },
  hideComment: async i => { pics.forEach(p => p.comments = p.comments.filter(c => c.id !== i)); },
  removePhoto: async p => { pics.find(x => x.id === p.id).status = 'removed'; }, reviewPhoto: async (p, ok) => { pics.find(x => x.id === p.id).status = ok ? 'approved' : 'declined'; },
  attendees: async i => copy(going[i] || []),
  residents: async () => [...users.map(u => ({id:u.email, name:u.full_name, email:u.email, address:u.address, blocked:!!u.blocked, address_ok:null})), ...names.map(([name,address]) => ({id:name, name, email:'sample@example.com', address, blocked:false, address_ok:null}))],
  block: async (i, b) => { const u = users.find(u => u.email === i); if (u) u.blocked = b; }, tempPassword: async () => 'cabin-example',
  saveEvent: async p => { let e = evs.find(e => e.id === p.id); if (!e) evs.push(e = {slug:id('x'), sessions:[]}); Object.assign(e, p, {id:e.id || id('e')}); },
  saveSession: async p => { let s = ses(p.id); if (!s) evs.find(e => e.id === p.event_id).sessions.push(s = {id:id('s')}); Object.assign(s, p, {id:s.id, starts_at:east(p.start), ends_at:p.end ? east(p.end) : null, capacity:+p.capacity || null, max_party:+p.max_party}); },
};
document.getElementById('notice').innerHTML = '<p style="background:#f6e3b4;color:#3a2a10;padding:10px max(5vw,16px)"><b>Private preview.</b> Sample sign-ups only, and nothing you enter is saved. Create a pretend account to try the RSVP, the survey and the photo gallery. You will also see the Organizer page, which residents never see.</p>';
}</script>`;
const html = fs.readFileSync(__dirname + '/index.html', 'utf8').replace(/<script src="https:\/\/cdn\.jsdelivr\.net[^>]*><\/script>\n/, '').replace('<!--PREVIEW-->', () => mock)
  .replace(/src="((?:logo|homes)\.webp)"/g, (_, n) => `src="${uri(n)}"`)
  .replace('src="art/${ART[e.slug] || \'community-event.svg\'}"', () => 'src="${PICS[ART[e.slug] || \'community-event.svg\']}"')
  .replace('const ART =', () => `const PICS = ${JSON.stringify(Object.fromEntries(fs.readdirSync(__dirname + '/art').map(n => [n, uri('art/' + n)])))};\nconst ART =`);
fs.writeFileSync(process.argv[2], html);
