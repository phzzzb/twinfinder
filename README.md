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

## Contributing / partner sites

Ideas, fixes and better screenshot parsing for other languages are welcome via issues and pull requests.
Running another Audio Twin finder and want to help people find each other across sites? Open an issue. Any exchange would only cover public twin descriptions with users’ explicit consent, never Instagram names.

## License

MIT for the code in this repository, see [LICENSE](LICENSE). Third-party parts keep their own licenses, see [THIRD_PARTY.md](THIRD_PARTY.md).
