"use strict";

/* ---------- Reference data (keys match the CHECK constraints in schema.sql) ---------- */

const SIGNS = [
  ["widder", "Aries"], ["stier", "Taurus"], ["zwillinge", "Gemini"], ["krebs", "Cancer"],
  ["loewe", "Leo"], ["jungfrau", "Virgo"], ["waage", "Libra"], ["skorpion", "Scorpio"],
  ["schuetze", "Sagittarius"], ["steinbock", "Capricorn"], ["wassermann", "Aquarius"], ["fische", "Pisces"],
];
const TIMES = [
  ["morgen", "Morning"], ["vormittag", "Late morning"], ["mittag", "Midday"],
  ["nachmittag", "Afternoon"], ["abend", "Evening"], ["nacht", "Night"],
];
const COUNTRY_CODES = ("AD AE AF AG AL AM AO AR AT AU AZ BA BB BD BE BF BG BH BI BJ BN BO BR BS BT BW BY BZ " +
  "CA CD CF CG CH CI CL CM CN CO CR CU CV CY CZ DE DJ DK DM DO DZ EC EE EG ER ES ET FI FJ FR GA GB GD GE GH " +
  "GM GN GQ GR GT GW GY HK HN HR HT HU ID IE IL IN IQ IR IS IT JM JO JP KE KG KH KM KN KR KW KZ LA LB LC LI " +
  "LK LR LS LT LU LV LY MA MC MD ME MG MK ML MM MN MO MR MT MU MV MW MX MY MZ NA NE NG NI NL NO NP NZ OM PA " +
  "PE PG PH PK PL PR PS PT PY QA RO RS RU RW SA SB SC SD SE SG SI SK SL SM SN SO SR SS SV SY SZ TD TG TH TJ " +
  "TL TM TN TR TT TW TZ UA UG US UY UZ VA VC VE VN VU XK YE ZA ZM ZW").split(" ");

const regionNames = new Intl.DisplayNames(["en"], { type: "region" });
const countryName = (c) => { try { return regionNames.of(c) || c; } catch { return c; } };
const COUNTRIES = COUNTRY_CODES.map((c) => [c, countryName(c)]).sort((a, b) => a[1].localeCompare(b[1], "en"));
const signName = (k) => (SIGNS.find((s) => s[0] === k) || [, ""])[1];
const timeName = (k) => (TIMES.find((s) => s[0] === k) || [, ""])[1];
const monthFmt = new Intl.DateTimeFormat("en", { month: "long", year: "numeric", timeZone: "UTC" });
const sinceName = (ym) => (/^\d{4}-\d{2}$/.test(ym || "") ? monthFmt.format(new Date(ym + "-01T00:00:00Z")) : "");
/* Same logic as person_fits() / detail_hits() / find_twins() in supabase/schema.sql. */
const normTxt = (t) => (t || "").normalize("NFD").replace(/\p{M}/gu, "").toLowerCase().replace(/[^\p{L}\p{N}]+/gu, "");
const normSong = (t) => normTxt((t || "").split(" – ")[0].split(" — ")[0].split(" - ")[0]);
// Does person o (country, age or listening age, star sign) fit twin description t?
const personFits = (t, o) => !!(t.country && t.country === o.country && t.sign && t.sign === o.sign &&
  t.age != null && (near(t.age, o.age) || near(t.age, o.lage)));
// Wrapped data is from earlier in the year, so allow a birthday in between.
function near(a, b) { return b != null && Math.abs(a - b) <= 1; }
function lev(a, b) {
  const d = Array.from({ length: b.length + 1 }, (_, i) => i);
  for (let i = 1; i <= a.length; i++) {
    let prev = d[0]; d[0] = i;
    for (let j = 1; j <= b.length; j++) { const tmp = d[j]; d[j] = Math.min(d[j] + 1, d[j - 1] + 1, prev + (a[i - 1] === b[j - 1] ? 0 : 1)); prev = tmp; }
  }
  return d[b.length];
}
// Same as fuzzy_eq() in SQL: equal, or 1 typo from 5 chars, 2 from 10 chars (normalized input).
const fuzzyEq = (a, b) => !!a && !!b && (a === b || (Math.min(a.length, b.length) >= 5 &&
  lev(a, b) <= (Math.min(a.length, b.length) >= 10 ? 2 : 1)));
function detailHits(t, o) {
  const hits = [];
  if (fuzzyEq(normTxt(t.city), normTxt(o.city))) hits.push("city");
  if (t.time && t.time === o.time) hits.push("time");
  if (t.since && t.since === o.since) hits.push("since");
  return hits;
}
const selfOf = (p) => ({ city: p.my_city, country: p.my_country, age: p.my_age, lage: p.my_listening_age, sign: p.my_sign, time: p.my_time, since: p.my_since });
const twinOf = (p) => ({ city: p.twin_city, country: p.twin_country, age: p.twin_age, sign: p.twin_sign, time: p.twin_time, since: p.twin_since });
function matchRow(me, o) {
  const f = personFits(twinOf(me), selfOf(o)), r = personFits(twinOf(o), selfOf(me));
  const hf = detailHits(twinOf(me), selfOf(o)), hr = detailHits(twinOf(o), selfOf(me));
  const mine = (me.shared_artists || []).map(normTxt).filter(Boolean);
  const ca = [...new Set((o.shared_artists || []).map((x) => x.trim()).filter((x) => mine.some((m) => fuzzyEq(m, normTxt(x)))))];
  const sm = fuzzyEq(normSong(me.shared_song), normSong(o.shared_song));
  // Same rule as find_twins(): "r" alone relies on a public description, so it needs non-public proof.
  const ok = (f && r) || (f && (ca.length > 0 || sm || hf.length > 0)) || (r && (ca.length >= 2 || sm));
  if (!ok) return null;
  return {
    instagram: o.instagram, city: o.my_city, country: o.my_country, age: o.my_age, sign: o.my_sign,
    fwd: f, rev: r, common_artists: ca, song_match: sm, shared_song: o.shared_song,
    details: f ? hf : [],
  };
}

/* ---------- Data access: Supabase or demo ---------- */

const cfg = window.TWIN_CONFIG || {};
const DEMO = !cfg.supabaseUrl || !cfg.supabaseAnonKey || !window.supabase;

function supabaseApi() {
  const sb = window.supabase.createClient(cfg.supabaseUrl, cfg.supabaseAnonKey);
  const check = ({ data, error }) => { if (error) throw error; return data; };
  return {
    async currentUser() { return (check(await sb.auth.getSession()).session || {}).user || null; },
    // Our old addresses forward visitors here with their login in the URL fragment (#tf=...),
    // so people keep their profile after the move. Only accepted when coming from those addresses
    // and when nobody is signed in here yet.
    async adoptSession() {
      const m = /^#tf=([^&]+)/.exec(location.hash);
      if (!m) return;
      history.replaceState(null, "", location.pathname + location.search);
      const OLD = ["https://twinfinder-57f.pages.dev", "https://twinfinder-app.netlify.app"];
      if (!OLD.some((o) => document.referrer.startsWith(o))) return;
      if ((await sb.auth.getSession()).data.session) return;
      try {
        const t = JSON.parse(atob(decodeURIComponent(m[1])));
        if (t && t.r) await sb.auth.setSession({ access_token: t.a || "", refresh_token: t.r });
      } catch (e) { console.warn("login handover failed", e); }
    },
    onAuthChange(cb) { sb.auth.onAuthStateChange((_e, session) => cb(session ? session.user : null)); },
    async start() { check(await sb.auth.signInAnonymously()); },
    async signOut() { await sb.auth.signOut(); },
    async count() { return check(await sb.rpc("twin_count")); },
    async getProfile(uid) { return check(await sb.from("profiles").select("*").eq("id", uid).maybeSingle()); },
    async saveProfile(uid, p) { check(await sb.from("profiles").upsert({ ...p, id: uid, updated_at: new Date().toISOString() })); },
    async deleteProfile(uid) {
      // Deletes the whole account incl. email (update 10). Older database: delete the profile only.
      const { error } = await sb.rpc("delete_me");
      if (error) check(await sb.from("profiles").delete().eq("id", uid));
      else await sb.auth.signOut();
    },
    // Email: optional, for "your twin joined" mails and signing in on another device.
    async emailState() {
      const u = (await sb.auth.getUser()).data.user;
      if (!u) return {};
      return { email: u.email && u.email_confirmed_at ? u.email : "", pending: u.new_email || (u.email && !u.email_confirmed_at ? u.email : "") };
    },
    async linkEmail(email) { check(await sb.auth.updateUser({ email }, { emailRedirectTo: location.origin + "/" })); },
    async emailSignIn(email) {
      check(await sb.auth.signInWithOtp({ email, options: { shouldCreateUser: false, emailRedirectTo: location.origin + "/" } }));
    },
    async findTwins() { return check(await sb.rpc("find_twins")) || []; },
    async stats() {
      // Count one visit per browser session; everything else just reads.
      let counted = false;
      try { counted = sessionStorage.getItem("tf-visit") === "1"; } catch {}
      if (!counted) {
        const h = await sb.rpc("hit");
        if (!h.error && h.data) {
          try { sessionStorage.setItem("tf-visit", "1"); sessionStorage.setItem("tf-visits", String(h.data.visits || "")); } catch {}
          return h.data;
        }
      }
      let visits = 0;
      try { visits = Number(sessionStorage.getItem("tf-visits")) || 0; } catch {}
      const r = await sb.rpc("twin_stats");
      if (!r.error && r.data) return { ...r.data, visits };
      return { people: check(await sb.rpc("twin_count")), pairs: null };
    },
    async recentLooking() { return check(await sb.rpc("recent_looking")) || []; },
    async lookingFor(country, age, sign) {
      return check(await sb.rpc("looking_for", { p_country: country, p_age: age, p_sign: sign || "" })) || [];
    },
  };
}

const descOf = (o) => ({ from_country: o.my_country, twin_city: o.twin_city, twin_country: o.twin_country,
  twin_age: o.twin_age, twin_sign: o.twin_sign, twin_time: o.twin_time, twin_since: o.twin_since });

function demoApi() {
  const KEY = "twinfinder-demo";
  const load = () => { try { return JSON.parse(localStorage.getItem(KEY)) || {}; } catch { return {}; } };
  const store = (s) => { try { localStorage.setItem(KEY, JSON.stringify(s)); } catch {} };
  const sample = (h, city, country, age, sign, time, since, twin, artists, song) => ({
    instagram: h, my_city: city, my_country: country, my_age: age, my_sign: sign, my_time: time, my_since: since,
    twin_city: twin[0], twin_country: twin[1], twin_age: twin[2], twin_sign: twin[3], twin_time: twin[4], twin_since: twin[5],
    shared_artists: artists, shared_song: song, twin_song: "",
  });
  const SAMPLES = [
    sample("example.riga", "Riga", "LV", 42, "steinbock", "nachmittag", "2020-03", ["Cologne", "DE", 27, "waage", "abend", "2016-09"], ["Calvin Harris", "Avicii"], "When Love Takes Over – David Guetta"),
    sample("example.riga2", "Rīga", "LV", 42, "steinbock", "abend", "2020-03", ["Vienna", "AT", 30, "fische", "nacht", "2019-01"], ["Robyn"], ""),
    sample("example.daugavpils", "Daugavpils", "LV", 42, "steinbock", "nacht", "2015-01", ["Vienna", "AT", 30, "fische", "nacht", "2019-01"], ["Robyn"], ""),
    sample("example.riga41", "Riga", "LV", 41, "steinbock", "abend", "2020-03", ["Vienna", "AT", 30, "fische", "nacht", "2019-01"], ["Calvin Harris"], ""),
    sample("example.lisbon", "Lisbon", "PT", 24, "krebs", "nacht", "2018-06", ["Cologne", "DE", 27, "waage", "abend", "2016-09"], ["Avicii", "Kygo"], ""),
    sample("example.oslo", "Oslo", "NO", 33, "loewe", "morgen", "2014-11", ["Hamburg", "DE", 35, "stier", "morgen", "2013-02"], ["Robyn"], ""),
  ];
  const listeners = [];
  return {
    async currentUser() { return load().user || null; },
    onAuthChange(cb) { listeners.push(cb); },
    async start() {
      const s = load(); s.user = { id: "demo-user" }; store(s);
      listeners.forEach((cb) => cb(s.user));
    },
    async signOut() { store({}); listeners.forEach((cb) => cb(null)); },
    async count() { return SAMPLES.length + (load().profile ? 1 : 0); },
    async getProfile() { return load().profile || null; },
    async saveProfile(_uid, p) {
      if (SAMPLES.some((x) => x.instagram === p.instagram)) throw { code: "23505" };
      const s = load(); s.profile = p; store(s);
    },
    async deleteProfile() { const s = load(); delete s.profile; store(s); },
    async emailState() { const s = load(); return { email: s.email || "", pending: "" }; },
    async linkEmail(email) { const s = load(); s.email = email; store(s); },
    async emailSignIn() {},
    async findTwins() {
      const me = load().profile;
      if (!me) return [];
      const rank = (x) => (x.fwd && x.rev ? 100 : 0) + x.common_artists.length * 10 + (x.song_match ? 5 : 0);
      return SAMPLES.map((o) => matchRow(me, o)).filter(Boolean).sort((a, b) => rank(b) - rank(a));
    },
    async stats() { return { people: await this.count(), pairs: 3, visits: 0 }; },
    async recentLooking() { return SAMPLES.map(descOf); },
    async lookingFor(country, age, sign) {
      return SAMPLES.filter((o) => o.twin_country === country && near(o.twin_age, age) && (!sign || o.twin_sign === sign)).map(descOf);
    },
  };
}

const api = DEMO ? demoApi() : supabaseApi();

/* ---------- UI helpers ---------- */

const $ = (id) => document.getElementById(id);
const VIEWS = ["view-login", "view-profile", "view-matches"];
function show(view) {
  VIEWS.forEach((v) => { $(v).hidden = v !== view; });
  $("boot").hidden = true;
  // Without an account, signing out would lose the profile for good, so this only exists in demo mode.
  $("logout").hidden = !DEMO || view === "view-login";
  window.scrollTo({ top: 0 });
}
function setMsg(el, text, kind) {
  el.textContent = text || "";
  el.className = "msg" + (kind ? " " + kind : "");
}
function fillSelect(sel, options, placeholder) {
  sel.replaceChildren(new Option(placeholder, ""), ...options.map(([v, l]) => new Option(l, v)));
}
function errorText(e) {
  if (e && e.code === "23505") return "That Instagram username is already taken here.";
  if (e && /rate limit/i.test(e.message || "")) return "Too many attempts. Wait a few minutes and try again.";
  if (e && /anonymous sign-ins are disabled/i.test(e.message || "")) return "Sign-up is switched off right now. Try again later.";
  return (e && e.message) ? "That didn’t work: " + e.message : "That didn’t work. Check your connection and try again.";
}

let user = null;
let profile = null;

/* ---------- Start ---------- */

let pendingCard = null; // fields read from a screenshot, applied once the form is shown

async function startSession() {
  const msg = $("login-msg");
  $("login-btn").disabled = true;
  try { await api.start(); }
  catch (e) { setMsg(msg, errorText(e), "error"); }
  finally { $("login-btn").disabled = false; }
}

$("login-btn").addEventListener("click", () => { setMsg($("login-msg"), "One moment …"); startSession(); });

$("card-file").addEventListener("change", async (ev) => {
  const files = [...(ev.target.files || [])];
  ev.target.value = "";
  if (!files.length) return;
  const msg = $("login-msg");
  $("upload-label").classList.add("busy");
  try {
    pendingCard = await readCards(files, (t) => setMsg(msg, t));
    setMsg(msg, "");
  } catch (e) {
    pendingCard = { _failed: true };
    console.warn(e);
  } finally { $("upload-label").classList.remove("busy"); }
  await startSession();
});

$("card-file-2").addEventListener("change", async (ev) => {
  const files = [...(ev.target.files || [])];
  ev.target.value = "";
  if (!files.length) return;
  try { applyCard(await readCards(files, (t) => setMsg($("ocr-msg"), t))); }
  catch (e) { console.warn(e); applyCard({ _failed: true }); }
});

$("logout").addEventListener("click", () => api.signOut());

/* ---------- Profile ---------- */

const ARTIST_IDS = ["artist_a", "artist_b"];
const FIELDS = ["my_city", "my_country", "my_age", "my_listening_age", "my_sign", "my_time", "my_since",
  "twin_city", "twin_country", "twin_age", "twin_sign", "twin_time", "twin_since", "shared_song", "instagram"];

function fillForm(p) {
  FIELDS.forEach((f) => { $(f).value = p && p[f] != null ? p[f] : ""; });
  const artists = (p && p.shared_artists) || [];
  ARTIST_IDS.forEach((id, i) => { $(id).value = artists[i] || ""; });
  $("consent").checked = !!p; // an existing profile has already given consent
  $("share_partners").checked = !!(p && p.share_partners);
  if (!p && !$("my_country").value) $("my_country").value = guessCountry();
  FIELDS.concat(ARTIST_IDS).forEach((f) => $(f).classList.remove("filled"));
  renderTwinPreview(!!p);
}

// Country from the browser language, e.g. de-DE -> DE. Only a suggestion.
function guessCountry() {
  for (const l of navigator.languages || [navigator.language || ""]) {
    const m = /[-_]([A-Za-z]{2})$/.exec(l);
    if (m && COUNTRY_CODES.includes(m[1].toUpperCase())) return m[1].toUpperCase();
  }
  return "";
}

// Show the twin as one clean card once the key details are there; fields stay one tap away.
function renderTwinPreview(collapse) {
  const v = (id) => $(id).value.trim();
  const ready = v("twin_country") && v("twin_age") && v("twin_sign");
  const on = !!(collapse && ready);
  $("twin-preview").hidden = !on;
  $("twin-fields").hidden = on;
  if (!on) return;
  $("tp-place").textContent = [v("twin_city"), countryName(v("twin_country"))].filter(Boolean).join(", ");
  $("tp-main").textContent = v("twin_age") + " · " + signName(v("twin_sign"));
  $("tp-sub").textContent = [timeName(v("twin_time")) ? "listens: " + timeName(v("twin_time")).toLowerCase() : "",
    sinceName(v("twin_since")) ? "since " + sinceName(v("twin_since")) : ""].filter(Boolean).join(" · ");
  const chip = (t) => { const e = document.createElement("span"); e.textContent = t; return e; };
  // Missing pieces show as grey placeholders; tapping one opens the field.
  const missing = (t, id) => {
    const b = document.createElement("button");
    b.type = "button"; b.className = "chip-missing"; b.textContent = "+ " + t;
    b.addEventListener("click", () => openTwinField(id));
    return b;
  };
  const artists = ARTIST_IDS.map(v).filter(Boolean);
  const chips = artists.map(chip);
  if (!artists.length) chips.push(missing("Shared artists", "artist_a"));
  chips.push(v("shared_song") ? chip("♪ " + v("shared_song")) : missing("Song you both played", "shared_song"));
  $("tp-chips").replaceChildren(...chips);
  $("tp-chips").hidden = false;
}
function openTwinField(id) {
  $("twin-preview").hidden = true; $("twin-fields").hidden = false;
  $("shared-more").open = true;
  $(id).focus();
}
$("twin-edit").addEventListener("click", () => openTwinField("twin_city"));

// Keep what was typed if the page is reloaded before saving (this tab only, never sent anywhere).
const DRAFT = "tf-draft";
function saveDraft() {
  if (profile) return;
  const d = {};
  FIELDS.concat(ARTIST_IDS).forEach((f) => { d[f] = $(f).value; });
  d.share_partners = $("share_partners").checked;
  try { sessionStorage.setItem(DRAFT, JSON.stringify(d)); } catch {}
}
function restoreDraft() {
  let d = null;
  try { d = JSON.parse(sessionStorage.getItem(DRAFT) || "null"); } catch {}
  if (!d) return false;
  FIELDS.concat(ARTIST_IDS).forEach((f) => { if (d[f]) $(f).value = d[f]; });
  $("share_partners").checked = !!d.share_partners;
  renderTwinPreview(true);
  return true;
}
function clearDraft() { try { sessionStorage.removeItem(DRAFT); } catch {} }
$("profile-form").addEventListener("input", saveDraft);
$("profile-form").addEventListener("change", saveDraft);

function readForm() {
  const v = (id) => $(id).value.trim();
  const num = (id) => { const n = parseInt(v(id), 10); return Number.isFinite(n) ? n : null; };
  return {
    instagram: v("instagram").replace(/^@+/, "").toLowerCase(),
    my_city: v("my_city"), my_country: v("my_country"), my_age: num("my_age"),
    my_sign: v("my_sign") || null, my_listening_age: num("my_listening_age"),
    my_time: v("my_time") || null, my_since: v("my_since") || null,
    twin_city: v("twin_city"), twin_country: v("twin_country"), twin_age: num("twin_age"),
    twin_sign: v("twin_sign") || null, twin_time: v("twin_time") || null, twin_since: v("twin_since") || null,
    shared_artists: [...new Set(ARTIST_IDS.map(v).filter(Boolean))],
    shared_song: v("shared_song"), twin_song: "",
    share_partners: $("share_partners").checked,
  };
}

function validate(p) {
  const missing = [];
  const flag = (id, bad, label) => {
    if (bad) { $(id).setAttribute("aria-invalid", "true"); if (label) missing.push(label); }
    else $(id).removeAttribute("aria-invalid");
  };
  const badAge = (a) => a == null || a < 13 || a > 120;
  flag("my_country", !p.my_country, "your country");
  const noAge = p.my_age == null && p.my_listening_age == null;
  flag("my_age", noAge || (p.my_age != null && badAge(p.my_age)), noAge ? "your listening age" : "an age between 13 and 120");
  flag("my_listening_age", noAge || (p.my_listening_age != null && badAge(p.my_listening_age)), noAge ? "" : "a listening age between 13 and 120");
  flag("my_sign", !p.my_sign, "your star sign");
  flag("twin_country", !p.twin_country, "your twin’s country");
  flag("twin_age", badAge(p.twin_age), "your twin’s age (13–120)");
  flag("twin_sign", !p.twin_sign, "your twin’s star sign");
  flag("instagram", !/^[a-z0-9._]{1,30}$/.test(p.instagram), "a valid Instagram username");
  flag("consent", !$("consent").checked, "your consent at the bottom");
  if ($("twin-fields").querySelector('[aria-invalid="true"]')) { $("twin-preview").hidden = true; $("twin-fields").hidden = false; }
  return missing;
}

$("profile-form").addEventListener("submit", async (ev) => {
  ev.preventDefault();
  const p = readForm();
  const msg = $("profile-msg");
  const missing = validate(p);
  if (missing.length) return setMsg(msg, "Still missing: " + missing.join(", ") + ".", "error");
  if (p.my_country === p.twin_country) {
    $("twin_country").setAttribute("aria-invalid", "true");
    $("twin-preview").hidden = true; $("twin-fields").hidden = false;
    return setMsg(msg, "Spotify always picks a twin in another country. Double-check your twin’s country.", "error");
  }
  $("save-btn").disabled = true;
  setMsg(msg, "Saving …");
  try {
    await api.saveProfile(user.id, p);
    profile = p;
    clearDraft();
    setMsg(msg, "");
    await showMatches();
  } catch (e) {
    if (e && e.code === "23505") $("instagram").setAttribute("aria-invalid", "true");
    setMsg(msg, errorText(e), "error");
  } finally { $("save-btn").disabled = false; }
});

$("edit").addEventListener("click", () => { fillForm(profile); $("cancel-edit").hidden = false; show("view-profile"); });
$("cancel-edit").addEventListener("click", () => showMatches());

$("delete").addEventListener("click", async () => {
  const btn = $("delete");
  if (btn.dataset.armed !== "1") { btn.dataset.armed = "1"; btn.textContent = "Sure? Click again to delete"; return; }
  btn.disabled = true;
  try {
    await api.deleteProfile(user.id);
    profile = null;
    clearDraft();
    fillForm(null);
    $("cancel-edit").hidden = true;
    await route(await api.currentUser()); // signed out after a full account delete
    refreshCount();
  } catch (e) { setMsg($("matches-msg"), errorText(e), "error"); }
  finally { btn.disabled = false; btn.dataset.armed = ""; btn.textContent = "Delete profile for good"; }
});

/* ---------- Email: notify when the twin joins, sign in on other devices ---------- */

const EMAIL_ON = !!cfg.emailEnabled || DEMO;
document.querySelectorAll(".email-only").forEach((el) => { el.hidden = !EMAIL_ON; });
const validEmail = (e) => /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(e);

async function renderNotify() {
  if (!EMAIL_ON) return;
  const st = await api.emailState().catch(() => ({}));
  const form = $("notify-form"), msg = $("notify-msg");
  if (st.email) { form.hidden = true; setMsg(msg, "✓ We’ll email " + st.email + " when your twin joins. You can sign in with it on any device.", "ok"); }
  else if (st.pending) { form.hidden = false; $("notify-email").value = st.pending; setMsg(msg, "Check your inbox and tap the link to confirm " + st.pending + ".", "ok"); }
  else { form.hidden = false; setMsg(msg, ""); }
}

$("notify-form").addEventListener("submit", async (ev) => {
  ev.preventDefault();
  const email = $("notify-email").value.trim().toLowerCase();
  const msg = $("notify-msg");
  if (!validEmail(email)) return setMsg(msg, "That doesn’t look like an email address.", "error");
  try {
    await api.linkEmail(email);
    if (DEMO) return renderNotify();
    setMsg(msg, "Almost done: check your inbox and tap the link to confirm.", "ok");
  } catch (e) {
    setMsg(msg, /already|registered|exists/i.test(e && e.message || "") ? "This email is already used for another profile. Sign in with it on the start page instead." : errorText(e), "error");
  }
});

$("signin-open").addEventListener("click", () => { $("signin-form").hidden = false; $("signin-email").focus(); });
$("signin-form").addEventListener("submit", async (ev) => {
  ev.preventDefault();
  const email = $("signin-email").value.trim().toLowerCase();
  const msg = $("signin-msg");
  if (!validEmail(email)) return setMsg(msg, "That doesn’t look like an email address.", "error");
  try {
    await api.emailSignIn(email);
    setMsg(msg, "If this email belongs to a profile, a sign-in link is on its way. Open it on this device.", "ok");
  } catch (e) { setMsg(msg, errorText(e), "error"); }
});

/* ---------- Matches ---------- */

function renderTwinSummary(p) {
  const box = $("my-twin");
  box.replaceChildren();
  const label = document.createElement("span");
  label.className = "label";
  label.textContent = "Looking for someone with";
  box.append(label);
  const parts = [
    ["Near", [p.twin_city, countryName(p.twin_country)].filter(Boolean).join(", ")],
    ["Age", p.twin_age != null ? String(p.twin_age) : ""],
    ["Star sign", signName(p.twin_sign)],
    ["Listens", timeName(p.twin_time)],
    ["On Spotify since", sinceName(p.twin_since)],
    ["Artists", (p.shared_artists || []).join(", ")],
    ["Song", p.shared_song],
  ];
  parts.filter(([, v]) => v).forEach(([k, v]) => {
    const s = document.createElement("span");
    const b = document.createElement("strong");
    b.textContent = v;
    s.append(k + ": ", b);
    box.append(s);
  });
}

// How many details line up, as a rough confidence (not a probability).
// Both cards describing each other is the strongest sign, then the "connected" card (artists, song).
function matchScore(r) {
  let s = r.fwd && r.rev ? 60 : 35;
  const ca = (r.common_artists || []).length;
  s += ca >= 2 ? 20 : ca === 1 ? 10 : 0;
  if (r.song_match) s += 10;
  const d = r.details || [];
  if (d.includes("city")) s += 5;
  if (d.includes("time")) s += 3;
  if (d.includes("since")) s += 2;
  return Math.min(100, s);
}

function renderMatch(r) {
  const li = $("match-tpl").content.firstElementChild.cloneNode(true);
  const score = matchScore(r);
  li.querySelector(".score-num").textContent = score + "%";
  li.querySelector(".score-bar i").style.width = score + "%";
  li.querySelector(".score-label").textContent = score >= 80 ? "very likely your twin" : score >= 55 ? "likely your twin" : "possible twin";
  li.querySelector(".city").textContent = r.city || "Unknown city";
  li.querySelector(".country").textContent = countryName(r.country);

  const badge = li.querySelector(".badge");
  if (r.fwd && r.rev) {
    badge.textContent = "Mutual twins";
    badge.classList.add("mutual");
    li.classList.add("top-match");
  } else if (r.fwd) {
    badge.textContent = "Fits your card";
    badge.classList.add("strong");
  } else {
    badge.textContent = "You fit their card";
    badge.classList.add("maybe");
  }

  const facts = [
    ["Age", r.age != null ? String(r.age) : "–"],
    ["Star sign", signName(r.sign) || "–"],
  ];
  const dl = li.querySelector(".facts");
  facts.forEach(([k, v]) => {
    const wrap = document.createElement("div");
    const dt = document.createElement("dt"); dt.textContent = k;
    const dd = document.createElement("dd"); dd.textContent = v;
    wrap.append(dt, dd);
    dl.append(wrap);
  });

  const DETAIL = { city: "same city", time: "same listening time", since: "same Spotify start" };
  const extras = [];
  if (r.common_artists && r.common_artists.length) extras.push("Same artists: " + r.common_artists.join(", "));
  if (r.song_match && r.shared_song) extras.push("Same song: " + r.shared_song);
  const det = (r.details || []).map((d) => DETAIL[d]).filter(Boolean);
  if (det.length) extras.push("Also matches: " + det.join(", "));
  li.querySelector(".extra").textContent = extras.join(" · ");

  const a = li.querySelector(".insta-link");
  const handle = String(r.instagram || "");
  if (/^[a-z0-9._]{1,30}$/.test(handle)) {
    a.href = "https://www.instagram.com/" + handle + "/";
    a.textContent = "@" + handle + " on Instagram";
  } else a.remove();
  return li;
}

async function showMatches() {
  show("view-matches");
  renderNotify();
  $("cancel-edit").hidden = true;
  renderTwinSummary(profile);
  $("matches").replaceChildren();
  $("no-matches").hidden = true;
  $("matches-title").textContent = "Searching …";
  setMsg($("matches-msg"), "");
  try {
    const rows = await api.findTwins();
    if (!rows.length) {
      $("matches-title").textContent = "No match yet";
      $("no-matches").hidden = false;
    } else {
      $("matches-title").textContent = rows.length === 1 ? "We found your twin" : rows.length + " possible twins";
      rows.sort((a, b) => matchScore(b) - matchScore(a));
      $("matches").replaceChildren(...rows.map(renderMatch));
    }
  } catch (e) {
    $("matches-title").textContent = "Search failed";
    setMsg($("matches-msg"), errorText(e), "error");
  }
  if (statsCache) statsCache.stale = true;
  refreshCount();
}

$("refresh").addEventListener("click", () => showMatches());

$("share-url").value = location.origin + location.pathname;
$("copy").addEventListener("click", async () => {
  const input = $("share-url");
  if (navigator.share) {
    try { await navigator.share({ title: "Twinfinder", text: "Find your Audio Twin from Wrapped:", url: input.value }); return; }
    catch (e) { if (e && e.name === "AbortError") return; }
  }
  try { await navigator.clipboard.writeText(input.value); $("copy").textContent = "Copied"; }
  catch { input.select(); $("copy").textContent = "Selected, now copy"; }
  setTimeout(() => { $("copy").textContent = "Share link"; }, 2500);
});

// Real numbers only, and only once they are big enough to mean something.
const SHOW_PEOPLE_FROM = 50, SHOW_VISITS_FROM = 500;
let statsCache = null;
// Views of our posts (owner's figure, 189,647) plus every site visit counted since 3 Dec 2026 (counter stood at 385).
const POST_VIEWS = 189647, VISITS_AT_START = 385;
async function refreshCount() {
  try {
    const st = statsCache && !statsCache.stale ? statsCache : await api.stats();
    statsCache = st;
    const people = Number(st && st.people) || 0, visits = Number(st && st.visits) || 0, pairs = Number(st && st.pairs) || 0;
    const put = (id, n, on) => { $(id).textContent = n.toLocaleString("en"); $(id).parentElement.hidden = !on; return on; };
    const a = put("stat-visits", visits, visits >= SHOW_VISITS_FROM);
    const b = put("stat-people", people, people >= SHOW_PEOPLE_FROM);
    const c = put("stat-pairs", pairs, people >= SHOW_PEOPLE_FROM && pairs > 0);
    // The visits/people line is switched off on purpose: the owner prefers only the post views in the header.
    $("stats").hidden = true;
    $("stats-tag").hidden = false;
    // Views of our posts on X & other socials (owner's figure), shown until the real sign-up count is big enough.
    $("count").hidden = false;
    $("count").textContent = (POST_VIEWS + Math.max(0, visits - VISITS_AT_START)).toLocaleString("en") + " views";
  } catch { /* the counter is optional */ }
}

/* ---------- Public: "is someone looking for you?" and the feed ---------- */

const shortMonth = new Intl.DateTimeFormat("en", { month: "short", year: "numeric", timeZone: "UTC" });
// "Basel, Schweiz" -> "Basel", "dublin" -> "Dublin" (people type it in all sorts of ways).
function cleanCity(c) {
  const first = String(c || "").split(",")[0].trim();
  return first.replace(/(^|[\s-])(\p{Ll})/gu, (m, sep, ch) => sep + ch.toUpperCase());
}

function renderDesc(d) {
  const li = $("desc-tpl").content.firstElementChild.cloneNode(true);
  li.querySelector(".desc-from").textContent = "Someone in " + countryName(d.from_country) + " is looking for";
  li.querySelector(".desc-main").textContent = [d.twin_age, signName(d.twin_sign)].filter(Boolean).join(" · ");
  const sub = [
    [cleanCity(d.twin_city), countryName(d.twin_country)].filter(Boolean).join(", "),
    timeName(d.twin_time) ? "listens: " + timeName(d.twin_time).toLowerCase() : "",
    /^\d{4}-\d{2}$/.test(d.twin_since || "") ? "joined " + shortMonth.format(new Date(d.twin_since + "-01T00:00:00Z")) : "",
  ].filter(Boolean);
  li.querySelector(".desc-sub").textContent = sub.join(" · ");
  return li;
}

// Let the strip drift slowly so it feels alive; stops for good as soon as someone touches it.
function autoScroll(el) {
  if (el._auto || matchMedia("(prefers-reduced-motion: reduce)").matches) return;
  el._auto = true;
  el.classList.add("auto");
  let stop = false, dir = 1;
  const halt = () => { stop = true; el.classList.remove("auto"); };
  ["pointerdown", "wheel", "touchstart", "keydown", "focusin"].forEach((e) => el.addEventListener(e, halt, { passive: true, once: true }));
  let pos = el.scrollLeft;
  const step = () => {
    if (stop) return;
    if (el.scrollWidth > el.clientWidth + 2) {
      pos += 0.35 * dir;
      if (pos >= el.scrollWidth - el.clientWidth) dir = -1;
      if (pos <= 0) dir = 1;
      el.scrollLeft = pos;
    }
    requestAnimationFrame(step);
  };
  setTimeout(() => requestAnimationFrame(step), 1500);
}

async function loadFeed() {
  try {
    const rows = await api.recentLooking();
    if (!rows.length) return;
    // People looking for someone in the visitor's country first, then the newest. 12 is enough to swipe.
    const here = guessCountry();
    const near = here ? rows.filter((r) => r.twin_country === here) : [];
    const shown = near.concat(rows.filter((r) => !near.includes(r))).slice(0, 12);
    const cta = document.createElement("li");
    cta.className = "desc cta";
    cta.innerHTML = '<p class="desc-from">Not you?</p><p class="desc-main">Your twin could be next</p>' +
      '<label class="btn-like" for="card-file">Upload your card</label>';
    $("feed").replaceChildren(...shown.map((r) => {
      const li = renderDesc(r);
      if (near.includes(r)) { li.classList.add("near"); li.querySelector(".desc-from").textContent += " someone in your country"; }
      return li;
    }), cta);
    autoScroll($("feed"));
    $("feed-eyebrow").textContent = near.length
      ? "Someone is looking for you in " + countryName(here) + "? · swipe"
      : "Newest people looking for their twin · swipe";
    $("feed-wrap").hidden = false;
  } catch { /* the feed is optional */ }
}

$("search-form").addEventListener("submit", async (ev) => {
  ev.preventDefault();
  const msg = $("search-msg");
  const country = $("s_country").value, age = parseInt($("s_age").value, 10), sign = $("s_sign").value;
  $("search-join").hidden = true;
  $("search-results").replaceChildren();
  if (!country || !(age >= 13 && age <= 120)) return setMsg(msg, "Choose your country and enter your listening age.", "error");
  $("search-btn").disabled = true;
  setMsg(msg, "Searching …");
  try {
    const rows = await api.lookingFor(country, age, sign);
    if (!rows.length) {
      setMsg(msg, "Nobody here is looking for you yet. Upload your card so your twin can find you when they join.");
    } else {
      setMsg(msg, rows.length === 1 ? "1 person might be looking for you:" : rows.length + " people might be looking for you:", "ok");
      $("search-results").replaceChildren(...rows.map(renderDesc));
      $("search-join").hidden = false;
    }
  } catch (e) { setMsg(msg, errorText(e), "error"); }
  finally { $("search-btn").disabled = false; }
});

$("search-join").addEventListener("click", () => {
  // Carry over what they just typed about themselves.
  pendingCard = { _self: { my_country: $("s_country").value, my_age: $("s_age").value, my_sign: $("s_sign").value } };
  setMsg($("login-msg"), "One moment …");
  startSession();
});

/* ---------- Reading the Audio Twin card from a screenshot (on the device, nothing is uploaded) ---------- */

let ocrWorker = null;
function loadScript(src) {
  return new Promise((ok, fail) => {
    const s = document.createElement("script");
    s.src = src; s.onload = ok; s.onerror = () => fail(new Error("Could not load " + src));
    document.head.append(s);
  });
}
async function getOcr(progress) {
  if (ocrWorker) return ocrWorker;
  if (!window.Tesseract) await loadScript("vendor/ocr/tesseract.min.js");
  const base = new URL("vendor/ocr/", location.href).href;
  ocrWorker = await window.Tesseract.createWorker("eng", 1, {
    workerPath: base + "worker.min.js", corePath: base, langPath: base.replace(/\/$/, ""),
    logger: (m) => { if (m.status === "recognizing text") progress("Reading your card … " + Math.round(m.progress * 100) + "%"); },
  });
  return ocrWorker;
}

// Big, high-contrast, dark text on light background: what the OCR reads best.
async function prepImage(file) {
  const bmp = await createImageBitmap(file);
  // Phone screenshots (tall images): cut off the status bar with clock and battery.
  const top = bmp.height > bmp.width * 1.6 ? Math.round(bmp.height * 0.06) : 0;
  const srcH = bmp.height - top;
  const scale = Math.min(2.5, Math.max(1000 / bmp.width, Math.min(1, 2400 / srcH)));
  const w = Math.round(bmp.width * scale), h = Math.round(srcH * scale);
  const c = document.createElement("canvas");
  c.width = w; c.height = h;
  const ctx = c.getContext("2d", { willReadFrequently: true });
  ctx.drawImage(bmp, 0, top, bmp.width, srcH, 0, 0, w, h);
  const img = ctx.getImageData(0, 0, w, h), d = img.data;
  let sum = 0;
  for (let i = 0; i < d.length; i += 4) { const y = 0.299 * d[i] + 0.587 * d[i + 1] + 0.114 * d[i + 2]; d[i] = y; sum += y; }
  const invert = sum / (d.length / 4) < 128;
  for (let i = 0; i < d.length; i += 4) {
    let y = invert ? 255 - d[i] : d[i];
    y = Math.max(0, Math.min(255, (y - 128) * 1.6 + 128));
    d[i] = d[i + 1] = d[i + 2] = y;
  }
  ctx.putImageData(img, 0, 0);
  return c;
}

const MONTHS = { jan: 1, feb: 2, mar: 3, mrz: 3, marz: 3, maerz: 3, apr: 4, may: 5, mai: 5, jun: 6, jul: 7, aug: 8, sep: 9, sept: 9, oct: 10, okt: 10, nov: 11, dec: 12, dez: 12 };
const SIGN_WORDS = {
  aries: "widder", widder: "widder", taurus: "stier", stier: "stier", gemini: "zwillinge", zwillinge: "zwillinge",
  cancer: "krebs", krebs: "krebs", leo: "loewe", lowe: "loewe", loewe: "loewe", virgo: "jungfrau", jungfrau: "jungfrau",
  libra: "waage", waage: "waage", scorpio: "skorpion", skorpion: "skorpion", sagittarius: "schuetze", schutze: "schuetze",
  schuetze: "schuetze", capricorn: "steinbock", steinbock: "steinbock", aquarius: "wassermann", wassermann: "wassermann",
  pisces: "fische", fische: "fische",
};
const COUNTRY_LOOKUP = (() => {
  const m = new Map();
  let de = null;
  try { de = new Intl.DisplayNames(["de"], { type: "region" }); } catch {}
  COUNTRY_CODES.forEach((c) => {
    m.set(normTxt(countryName(c)), c);
    if (de) { try { m.set(normTxt(de.of(c)), c); } catch {} }
  });
  [["usa", "US"], ["us", "US"], ["unitedstatesofamerica", "US"], ["america", "US"], ["uk", "GB"], ["england", "GB"],
   ["scotland", "GB"], ["wales", "GB"], ["greatbritain", "GB"], ["uae", "AE"], ["holland", "NL"], ["czechia", "CZ"],
   ["southkorea", "KR"], ["korea", "KR"], ["turkiye", "TR"], ["russia", "RU"], ["vietnam", "VN"]].forEach(([k, v]) => m.set(k, v));
  return m;
})();
const plain = (t) => (t || "").normalize("NFD").replace(/\p{M}/gu, "").toLowerCase();

function parseCard(raw) {
  // Drop clock times and percentages from the phone's status bar ("19:56", "28%").
  raw = (raw || "").replace(/\b\d{1,2}[:.]\d{2}\b/g, " ").replace(/\b\d{1,3}\s?%/g, " ")
    .replace(/(\d)[&§$*'´`|°]+(\d)/g, "$1$2"); // grain on the card turns "42" into "4&2"
  const text = plain(raw);
  const lines = text.split(/\n+/).map((l) => l.trim()).filter(Boolean);
  const flat = lines.join(" \n ");
  const out = {};

  // Artists, if the card shows "you both switch from X to Y".
  // "We both seamlessly switch from X to Y." / "Wir beide wechseln nahtlos von X zu Y."
  const flatRaw = raw.replace(/\s*\n\s*/g, " ");
  const art = flatRaw.match(/(?:switch\w*|transition\w*|go|wechsel\w*|springen)\s+(?:\w+\s+){0,2}?(?:from|von)\s+(.+?)\s+(?:to|into|zu)\s+(.+?)(?:[.!]\s|[.!]?$)/i);
  if (art) out.artists = [art[1], art[2]].map((x) => x.replace(/[.,!]+$/, "").trim()).filter((x) => x.length > 1 && x.length < 60);
  // "We both played "Song" by Artist more than 3 times" / „Song“ von Artist
  const song = flatRaw.match(/[»«„"“”‘’']\s*([^»«„"“”]{2,80}?)\s*[»«„"“”‘’']\s*(?:von|by)\s/i);
  if (song) out.song = song[1].trim();

  // Not the twin card: only look for your own listening age ("listening age 23", "like a 23-year-old").
  const isTwin = /audio[\s-]*twin|close to|located|n\w{1,2}he von|in der n\w{1,3}he/.test(text);
  if (!isTwin) {
    const la = flat.match(/(?:listening age|horalter|hor-alter|musikalische\w* alter|listening-age)[^0-9]{0,60}\b(\d{2})\b/) ||
      flat.match(/\blike an? (\d{2})[\s-]*year/) || flat.match(/\bwie (?:ein|eine)\w* (\d{2})[\s-]*jahr/);
    const n = la ? parseInt(la[1], 10) : NaN;
    if (n >= 13 && n <= 99) out.my_age = n;
    return out;
  }

  // Location: the line after "located close to:" / "near", or the same line.
  let loc = "";
  const LOC = /close to|located|near|n\w{1,2}he von|in der n\w{1,3}he|nahe/;
  const li = lines.findIndex((l) => LOC.test(l));
  if (li >= 0) {
    const after = lines[li].replace(/^.*?(located close to|close to|located near|in der n\w{1,3}he von|n\w{1,2}he von|near|located|nahe)\s*:?\s*/, "");
    loc = after.length > 2 ? after : (lines[li + 1] || "");
  }
  const tryCountry = (s) => COUNTRY_LOOKUP.get(normTxt(s));
  if (loc.includes(",")) {
    const parts = loc.split(",");
    const cc = tryCountry(parts[parts.length - 1]);
    if (cc) { out.twin_country = cc; out.twin_city = parts.slice(0, -1).join(",").trim(); }
  }
  if (!out.twin_country) {
    for (const l of lines) {
      const cc = tryCountry(l.replace(/.*,/, ""));
      if (cc) { out.twin_country = cc; if (l.includes(",")) out.twin_city = l.slice(0, l.lastIndexOf(",")).trim(); break; }
    }
  }
  if (out.twin_city) out.twin_city = out.twin_city.replace(/[^\p{L}\p{N} .'-]/gu, "").trim().replace(/\b\p{L}/gu, (c) => c.toUpperCase());

  // Star sign: first sign word anywhere.
  for (const w of text.split(/[^a-z]+/)) { if (SIGN_WORDS[w]) { out.twin_sign = SIGN_WORDS[w]; break; } }

  // Joined: "december 2023" / "dez. 2023".
  const sm = flat.match(/\b(jan|feb|mar|mrz|marz|maerz|apr|may|mai|jun|jul|aug|sept|sep|oct|okt|nov|dec|dez)[a-z]*\.?\s*\n?\s*((?:19|20)\d\d)\b/);
  if (sm) out.twin_since = sm[2] + "-" + String(MONTHS[sm[1]]).padStart(2, "0");

  // Age: the first standalone two-digit number, preferring one right after "age"/"alter".
  const am = flat.match(/\b(?:age|alter)\b[^0-9]{0,40}\b(\d{2})\b/);
  const ageLine = lines.find((l) => /^\d{2}(\s|$)/.test(l) && !/[:%]/.test(l));
  const a = parseInt(am ? am[1] : ageLine || "", 10);
  if (a >= 13 && a <= 99) out.twin_age = a;

  // Usual listening time.
  const tm = [[/night|nacht(?!m)/, "nacht"], [/evening|abend/, "abend"], [/afternoon|nachmittag/, "nachmittag"],
    [/late morning|vormittag/, "vormittag"], [/midday|noon|lunch|mittag/, "mittag"], [/morning|morgen|fruh/, "morgen"]];
  const lx = lines.findIndex((l) => /listen|hort/.test(l));
  const listen = lx >= 0 ? lines.slice(lx, lx + 3).join(" ") : text;
  for (const [re, key] of tm) if (re.test(listen)) { out.twin_time = key; break; }
  return out;
}

async function readCard(file, progress) {
  const [worker, canvas] = await Promise.all([getOcr(progress), prepImage(file)]);
  const { data } = await worker.recognize(canvas);
  const first = parseCard(data.text || "");
  // Very large lone numbers (like the listening age) are skipped by the normal layout mode;
  // "sparse text" mode finds them.
  const needsAge = first.my_age == null && first.twin_age == null;
  if (!needsAge) return first;
  await worker.setParameters({ tessedit_pageseg_mode: "11" });
  let d2;
  try { ({ data: d2 } = await worker.recognize(canvas)); }
  finally { await worker.setParameters({ tessedit_pageseg_mode: "3" }); }
  const merged = parseCard((data.text || "") + "\n" + (d2.text || ""));
  return Object.assign({}, merged, first);
}

// Several screenshots: read one after another, first value found for each field wins.
async function readCards(files, progress) {
  progress("Loading the card reader …");
  const out = { _read: 0 };
  for (const [i, f] of files.slice(0, 6).entries()) {
    const label = files.length > 1 ? "Reading screenshot " + (i + 1) + " of " + files.length + " …" : "Reading your card …";
    progress(label);
    try {
      const r = await readCard(f, (t) => progress(files.length > 1 ? label.replace(" …", "") + " · " + t.replace(/^Reading your card … /, "") : t));
      Object.entries(r).forEach(([k, v]) => {
        if (k === "artists") out.artists = [...new Set([...(out.artists || []), ...v])].slice(0, 2);
        else if (out[k] == null) out[k] = v;
      });
      out._read++;
    } catch (e) { console.warn(e); }
  }
  if (!out._read) out._failed = true;
  return out;
}

function applyCard(c) {
  const msg = $("ocr-msg");
  if (c && c._self) {
    Object.entries(c._self).forEach(([k, v]) => { if (v) $(k).value = v; });
    Object.keys(c._self).forEach((k) => { if (c._self[k]) $(k).classList.add("filled"); });
    return setMsg(msg, "We filled in your details from the link. Now add your own twin from your Wrapped, or read it from a screenshot.", "ok");
  }
  const set = (id, v) => { if (v != null && v !== "") { $(id).value = v; $(id).classList.add("filled"); } };
  set("twin_city", c && c.twin_city); set("twin_country", c && c.twin_country);
  set("twin_age", c && c.twin_age); set("twin_sign", c && c.twin_sign);
  set("twin_time", c && c.twin_time); set("twin_since", c && c.twin_since);
  if (c && c.artists) {
    // Keep what is already typed, add new names into the empty slots.
    const have = new Set(ARTIST_IDS.map((id) => normTxt($(id).value)).filter(Boolean));
    const fresh = c.artists.filter((a) => !have.has(normTxt(a)));
    ARTIST_IDS.forEach((id) => { if (!$(id).value && fresh.length) set(id, fresh.shift()); });
  }
  if (c && c.song && !$("shared_song").value) set("shared_song", c.song);
  set("my_listening_age", c && c.my_age); // the "listening age" card, not your real age
  const got = ["twin_city", "twin_country", "twin_age", "twin_sign", "twin_time", "twin_since"].filter((k) => c && c[k] != null && c[k] !== "").length;
  const parts = [];
  if (got) parts.push(got >= 4 ? "your twin’s details" : "part of your twin’s details");
  if (c && c.my_age) parts.push("your listening age (" + c.my_age + ")");
  if (c && c.artists) parts.push("your artists");
  if (c && c.song) parts.push("your song");
  if (!c || c._failed || !parts.length) setMsg(msg, "Couldn’t read that. Type it in below, or try a sharper screenshot of the twin card.", "error");
  else setMsg(msg, got >= 3 ? "✓ Read from your screenshot. Tap Edit if something’s off." : "Read " + parts.join(", ") + ". Please fill in the rest.", "ok");
  renderTwinPreview(got >= 3);
  saveDraft();
}

/* ---------- "Let your twin find you": personal twin link + story image ---------- */

const SITE = location.origin + location.pathname;
const shortSince = (ym) => (/^\d{4}-\d{2}$/.test(ym || "") ? shortMonth.format(new Date(ym + "-01T00:00:00Z")) : "");

function twinLink(p) {
  const q = new URLSearchParams();
  q.set("c", p.twin_country); q.set("a", String(p.twin_age)); q.set("s", p.twin_sign || "");
  if (p.twin_city) q.set("city", p.twin_city);
  if (p.twin_time) q.set("t", p.twin_time);
  if (p.twin_since) q.set("j", p.twin_since);
  if (p.my_country) q.set("from", p.my_country);
  return SITE + "?" + q.toString();
}

function readTwinLink() {
  const q = new URLSearchParams(location.search);
  const c = (q.get("c") || "").toUpperCase(), a = parseInt(q.get("a"), 10), s = q.get("s") || "";
  if (!COUNTRY_CODES.includes(c) || !(a >= 13 && a <= 120) || (s && !SIGNS.some((x) => x[0] === s))) return null;
  const t = q.get("t"), j = q.get("j"), from = (q.get("from") || "").toUpperCase();
  return {
    country: c, age: a, sign: s, city: (q.get("city") || "").slice(0, 80),
    time: TIMES.some((x) => x[0] === t) ? t : "", since: /^\d{4}-\d{2}$/.test(j || "") ? j : "",
    from: COUNTRY_CODES.includes(from) ? from : "",
  };
}

function clearTwinLink() { history.replaceState(null, "", location.pathname); }

function showTwinLinkBanner() {
  const d = readTwinLink();
  if (!d) return;
  $("lb-from").textContent = d.from ? "Someone in " + countryName(d.from) + " is looking for their Audio Twin" : "Someone is looking for their Audio Twin";
  $("lb-title").textContent = [d.age, signName(d.sign)].filter(Boolean).join(" · ");
  $("lb-sub").textContent = [
    "near " + [d.city, countryName(d.country)].filter(Boolean).join(", "),
    d.time ? "listens: " + timeName(d.time).toLowerCase() : "",
    d.since ? "joined " + shortSince(d.since) : "",
  ].filter(Boolean).join(" · ");
  $("looking-banner").hidden = false;
  $("lb-yes").onclick = () => {
    pendingCard = { _self: { my_country: d.country, my_age: d.age, my_sign: d.sign, my_city: d.city, my_time: d.time, my_since: d.since } };
    clearTwinLink();
    setMsg($("login-msg"), "One moment …");
    startSession();
  };
  $("lb-no").onclick = () => { $("looking-banner").hidden = true; clearTwinLink(); };
}

async function makeStory(p) {
  const W = 1080, H = 1920;
  const c = document.createElement("canvas");
  c.width = W; c.height = H;
  const x = c.getContext("2d");
  try {
    await Promise.all(["800 100px 'Bricolage Grotesque'", "500 40px 'Bricolage Grotesque'", "500 40px Inter", "600 40px Inter"].map((f) => document.fonts.load(f)));
  } catch {}
  const D = "'Bricolage Grotesque', 'Arial Black', sans-serif", B = "Inter, system-ui, sans-serif";
  const LIME = "#cdf564", LAV = "#b9a2ff", PINK = "#f37aa0", TXT = "#f4f4f0", MUT = "#a8a8a0";
  x.fillStyle = "#121212"; x.fillRect(0, 0, W, H);
  const glow = (cx, cy, r, col) => { const g = x.createRadialGradient(cx, cy, 0, cx, cy, r); g.addColorStop(0, col); g.addColorStop(1, "rgba(0,0,0,0)"); x.fillStyle = g; x.fillRect(0, 0, W, H); };
  glow(950, 250, 750, "rgba(185,162,255,0.30)");
  glow(80, 1750, 800, "rgba(243,122,160,0.22)");
  glow(120, 120, 500, "rgba(205,245,100,0.12)");
  x.textAlign = "center"; x.textBaseline = "alphabetic";
  const fit = (text, font, size, max) => { let s = size; do { x.font = font.replace("{s}", s); s -= 2; } while (x.measureText(text).width > max && s > 20); };
  // logo
  x.lineWidth = 7;
  x.strokeStyle = LIME; x.beginPath(); x.arc(W / 2 - 150, 175, 24, 0, Math.PI * 2); x.stroke();
  x.strokeStyle = LAV; x.beginPath(); x.arc(W / 2 - 118, 175, 24, 0, Math.PI * 2); x.stroke();
  x.fillStyle = TXT; x.font = `800 52px ${D}`; x.textAlign = "left"; x.fillText("twinfinder", W / 2 - 80, 193); x.textAlign = "center";
  // headline
  x.fillStyle = MUT; x.font = `500 52px ${B}`; x.fillText("I’m looking for", W / 2, 470);
  x.fillStyle = LIME; fit("my Audio Twin", `800 {s}px ${D}`, 130, 900); x.fillText("my Audio Twin", W / 2, 610);
  // card
  const cx = 110, cy = 700, cw = W - 220, ch = 640;
  x.fillStyle = "#1e1e1e"; x.strokeStyle = "#3a3a3a"; x.lineWidth = 3;
  x.beginPath(); x.roundRect(cx, cy, cw, ch, 56); x.fill(); x.stroke();
  x.fillStyle = LIME; x.font = `500 38px ${B}`; x.fillText("located close to:", W / 2, cy + 100);
  const place = [p.twin_city, countryName(p.twin_country)].filter(Boolean).join(", ").toLowerCase();
  fit(place, `800 {s}px ${D}`, 84, cw - 80); x.fillText(place, W / 2, cy + 200);
  const col = (lx, label, val, y) => {
    x.fillStyle = LIME; x.font = `500 36px ${B}`; x.fillText(label, lx, y);
    fit(val, `800 {s}px ${D}`, 76, cw / 2 - 50); x.fillText(val, lx, y + 82);
  };
  col(W / 2 - cw / 4, "age", String(p.twin_age), cy + 320);
  col(W / 2 + cw / 4, "star sign", signName(p.twin_sign).toLowerCase() || "?", cy + 320);
  const listens = timeName(p.twin_time).toLowerCase(), joined = shortSince(p.twin_since).toLowerCase();
  if (listens || joined) {
    if (listens) col(joined ? W / 2 - cw / 4 : W / 2, "usually listens", listens, cy + 500);
    if (joined) col(listens ? W / 2 + cw / 4 : W / 2, "joined", joined, cy + 500);
  }
  // question
  x.fillStyle = TXT; fit("Is this you?", `800 {s}px ${D}`, 140, 940); x.fillText("Is this you?", W / 2, 1530);
  x.fillStyle = MUT; x.font = `500 40px ${B}`; x.fillText("Upload your Wrapped twin card to match", W / 2, 1610);
  // url pill
  const url = location.host || "audiotwin.pages.dev";
  x.font = `800 46px ${D}`; const uw = x.measureText(url).width + 100;
  x.fillStyle = LIME; x.beginPath(); x.roundRect(W / 2 - uw / 2, 1680, uw, 104, 52); x.fill();
  x.fillStyle = "#121212"; x.fillText(url, W / 2, 1748);
  return new Promise((ok) => c.toBlob(ok, "image/png"));
}

$("story-btn").addEventListener("click", async () => {
  const msg = $("share-msg");
  if (!profile) return;
  $("story-btn").disabled = true;
  setMsg(msg, "Making your image …");
  try {
    const blob = await makeStory(profile);
    const file = new File([blob], "find-my-audio-twin.png", { type: "image/png" });
    const link = twinLink(profile);
    if (navigator.canShare && navigator.canShare({ files: [file] })) {
      try { await navigator.clipboard.writeText(link); } catch {}
      await navigator.share({ files: [file], text: "Is this you? Find out: " + link });
      setMsg(msg, "Tip: add your twin link as a link sticker. It’s copied to your clipboard.", "ok");
    } else {
      const a = document.createElement("a");
      a.href = URL.createObjectURL(blob); a.download = file.name; a.click();
      setTimeout(() => URL.revokeObjectURL(a.href), 5000);
      setMsg(msg, "Image saved. Post it and add your twin link.", "ok");
    }
  } catch (e) {
    if (!(e && e.name === "AbortError")) setMsg(msg, "Couldn’t make the image: " + (e && e.message || e), "error");
    else setMsg(msg, "");
  } finally { $("story-btn").disabled = false; }
});

$("link-btn").addEventListener("click", async () => {
  if (!profile) return;
  const link = twinLink(profile);
  try { await navigator.clipboard.writeText(link); setMsg($("share-msg"), "Link copied. Paste it as a link sticker or in your bio.", "ok"); }
  catch { setMsg($("share-msg"), link, "ok"); }
});

/* ---------- Boot ---------- */

async function route(u) {
  user = u;
  if (!user) {
    profile = null; show("view-login");
    if (EMAIL_ON && new URLSearchParams(location.search).get("login")) { $("signin-form").hidden = false; }
    return;
  }
  try { profile = await api.getProfile(user.id); }
  catch (e) { profile = null; setMsg($("profile-msg"), errorText(e), "error"); }
  if (profile) await showMatches();
  else {
    fillForm(null);
    restoreDraft();
    show("view-profile");
    if (pendingCard) { applyCard(pendingCard); pendingCard = null; }
  }
}

(async function init() {
  ["my_country", "twin_country"].forEach((id) => fillSelect($(id), COUNTRIES, "Choose country"));
  ["my_sign", "twin_sign"].forEach((id) => fillSelect($(id), SIGNS, "Star sign"));
  ["my_time", "twin_time"].forEach((id) => fillSelect($(id), TIMES, "Time of day"));
  fillSelect($("s_country"), COUNTRIES, "Choose country");
  fillSelect($("s_sign"), SIGNS, "Any");
  showTwinLinkBanner();
  loadFeed();
  $("demo-banner").hidden = !DEMO;

  if (api.adoptSession) await api.adoptSession();
  let lastId;
  api.onAuthChange((u) => {
    const id = u ? u.id : null;
    if (id === lastId) return;
    lastId = id;
    route(u);
  });
  try {
    const u = await api.currentUser();
    if (lastId === undefined) { lastId = u ? u.id : null; await route(u); }
  } catch (e) {
    show("view-login");
    setMsg($("login-msg"), errorText(e), "error");
  }
  refreshCount();
})();
