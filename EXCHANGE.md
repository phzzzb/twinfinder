# Open Twin Exchange

A small, open standard that lets independent “find your match” sites help their users find each other across sites, **without copying anyone’s data into a central pool**.

It was written for Spotify Wrapped Audio Twin finders, but the pattern works for any viral “find the person who matches your card” trend.

## Why federated and not one shared database

A shared database sounds simpler, but every site would hand its users’ data to whoever runs it. That operator becomes responsible for everyone’s data, and every user would need to agree to that.

In the exchange, each site keeps its own data and answers questions:

1. Site A’s user has a twin card. Site A asks site B: “Is someone with this card on your site?”
2. Site B compares on its own server and answers only **“yes, maybe here” + how strong + a link**. It never sends back names, cities, ages, artists or contact details.
3. Site A tells its user “Your twin may be on site B, add your card there too.” The twins meet on site B under site B’s rules.

## Privacy rules every participant follows

- **Opt-in only.** A profile is only checked if its user ticked a box like “Also look on other Audio Twin sites”. Off by default.
- **Answers carry no personal data.** Only `kind`, `strength` and `site`.
- **Questions carry only what is needed.** The asking site sends its own user’s card details, only for users who opted in on that site, and the answering site does not store them.
- **Keys per site.** Every participant gets its own key, can be rate limited and can be switched off.
- **Contact details never leave a site.** Instagram, email and similar stay where the user entered them.
- Each site names the exchange and its partners in its own privacy policy.

## The request

`POST` with JSON. Field names below are for Audio Twin; another trend would use its own card fields.

| Field | Meaning |
|---|---|
| `p_key` | Your partner key |
| `p_country`, `p_age`, `p_sign`, `p_city` | Your user, as Wrapped describes them (ISO country code, age or listening age, English star sign, nearest big city) |
| `p_twin_country`, `p_twin_age`, `p_twin_sign`, `p_twin_city` | The twin on your user’s card |
| `p_artists`, `p_song` | Optional: artists and song the card says they share |

## The answer

A list of rows, possibly empty:

| Field | Values |
|---|---|
| `kind` | `your_twin_may_be_here` (someone there fits your user’s twin card) or `someone_here_is_looking_for_you` (someone there has a card describing your user) |
| `strength` | `strong` (city, an artist or the song also match) or `possible` (country, age ±1 and star sign match) |
| `site` | Where to send your user |

## Twinfinder’s endpoint

```bash
curl -X POST "https://jfpubqwzvdfzxfcmmtag.supabase.co/rest/v1/rpc/exchange_match" \
  -H "apikey: sb_publishable_mvycZp2PrcGfTMnbtSwfjA_BQohaR7V" \
  -H "Content-Type: application/json" \
  -d '{"p_key":"tx_…","p_country":"DE","p_age":31,"p_sign":"aries","p_city":"Berlin",
       "p_twin_country":"LV","p_twin_age":42,"p_twin_sign":"capricorn","p_twin_city":"Riga",
       "p_artists":["Taylor Swift"],"p_song":"Blinding Lights"}'
```

Want a key, or want us to query your site too? Open an issue with your site’s URL.

The reference implementation is `exchange_match()` in [`supabase/update-11-exchange.sql`](supabase/update-11-exchange.sql) (Postgres/Supabase, about 60 lines).

## Reusing it for other trends

Keep the shape, swap the card:

1. Pick the fields that appear on the shareable card (here: country, age, star sign, city, artists, song).
2. Decide what counts as `possible` (the fields everyone has) and `strong` (one rarer field also matches).
3. Keep the rules above: opt-in, keys, answers without personal data.
