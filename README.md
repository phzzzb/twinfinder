# Twinfinder

Find the real person behind your **Spotify Wrapped 2026 Audio Twin**.
Live: **https://audiotwin.pages.dev**

Upload a screenshot of your Audio Twin card (and the “how you’re connected” card). The page reads it **in your browser**, fills in your twin’s details, and you add a few things about yourself plus your Instagram. When your twin does the same, you both see each other’s Instagram.

Unofficial fan project, not affiliated with Spotify.

## How it works

- **No build step.** Plain `index.html`, `style.css`, `app.js` in `public/`.
- **Screenshot reading** runs locally with [Tesseract.js](https://github.com/naptha/tesseract.js) (self-hosted in `public/vendor/ocr/`). Images never leave the device.
- **Backend:** [Supabase](https://supabase.com) with anonymous sign-in (no email, no password), row-level security and a few `SECURITY DEFINER` functions. Nobody can read other profiles directly.

### Matching

Your twin card describes your twin: country, city, age, star sign, usual listening time, “on Spotify since”, plus the artists and song you share.

- A person **fits** a twin description when country and star sign match exactly and the age is within **±1 year** of their age *or* listening age (Wrapped data is from earlier in the year).
- City names are compared with a small typo tolerance (Levenshtein), so OCR slips still match.
- You are shown as a match when
  - you fit each other’s descriptions **both ways**, or
  - one side fits and something extra lines up: a shared artist, the shared song, or a hidden detail (city, listening time, start month).
  - Fitting only the other way needs at least two shared artists or the song.
- Instagram is only returned by `find_twins()` for those matches.

The same rules exist twice: in SQL (`supabase/schema.sql`, used live) and in `app.js` (demo mode).

## Run locally

```bash
python3 -m http.server 8765 --directory public
```

With an empty `public/config.js` the page runs in **demo mode** with example profiles stored in your browser.

## Your own backend

1. Create a Supabase project.
2. SQL Editor → paste `supabase/schema.sql` → Run. (`update-*.sql` are the incremental changes that were applied to the live database; `schema.sql` already contains them.)
3. Authentication → Sign In / Providers → enable **anonymous sign-ins**.
4. Put the project URL and the **publishable** key into `public/config.js`. Never put the secret / service-role key anywhere in this repo.
5. Deploy `public/` to any static host (Cloudflare Pages, Netlify, Vercel, GitHub Pages).

If you run it publicly you are the data controller: adapt `privacy.html` and `contact.html` to yourself.

## Email: “your twin joined” + sign in on any device (optional)

Visitors stay anonymous by default. On the matches page they can add an email:

- Supabase turns the anonymous account into an email account (`auth.updateUser`). The email lives in Supabase Auth, not in `profiles`.
- When a new or edited profile matches someone with a confirmed email, a database trigger (`notify_matches`, see `supabase/update-10-email.sql`) sends one mail through the [Brevo](https://www.brevo.com) API via `pg_net`. `notify_log` prevents duplicates.
- On another device, “Already joined? Sign in with your email” sends a magic link (`signInWithOtp`, no new accounts).
- “Delete profile” calls `delete_me()`, which removes the whole account including the email.

Setup: run `update-10-email.sql`, store `brevo_api_key` and `brevo_sender` with `vault.create_secret(...)`, configure custom SMTP and the site URL in Supabase Auth, then set `emailEnabled: true` in `public/config.js`.

## Partner API (for other Audio Twin finders)

Users who tick **“Also look on other Audio Twin sites”** can be found from other sites. Instagram names are never returned. If a match comes back, send your user to the `site` URL so both twins end up in one place.

```bash
curl -X POST "https://jfpubqwzvdfzxfcmmtag.supabase.co/rest/v1/rpc/partner_match" \
  -H "apikey: sb_publishable_mvycZp2PrcGfTMnbtSwfjA_BQohaR7V" \
  -H "Content-Type: application/json" \
  -d '{"p_country":"DE","p_age":31,"p_sign":"aries",
       "p_twin_country":"LV","p_twin_age":42,"p_twin_sign":"capricorn"}'
```

| Parameter | Meaning |
|---|---|
| `p_country`, `p_age`, `p_sign` | Your user, as Wrapped would describe them (ISO country code, age or listening age, star sign in English) |
| `p_twin_country`, `p_twin_age`, `p_twin_sign` | The twin on your user’s card |

Each row has `kind` (`your_twin_may_be_here` or `someone_here_is_looking_for_you`), `city`, `country`, `age`, `listening_age`, `sign`, `listens`, `since`, `artists`, `song`, `site`. Ages match within ±1 year. Use city, artists and song to confirm before you show anything to your user.

Run the same idea on your side and open an issue, and we will query yours too.

## Contributing / partner sites

Ideas, fixes and better screenshot parsing for other languages are welcome via issues and pull requests.
Running another Audio Twin finder and want to help people find each other across sites? Open an issue. Any exchange would only cover public twin descriptions with users’ explicit consent, never Instagram names.

## License

MIT for the code in this repository, see [LICENSE](LICENSE). Third-party parts keep their own licenses, see [THIRD_PARTY.md](THIRD_PARTY.md).
