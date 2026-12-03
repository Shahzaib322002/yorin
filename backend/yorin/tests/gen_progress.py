# Synthetic progress rows shaped like the live numbers (aggregates only, no live values).
# Output: TSV for COPY public.progress (user_id, item_key, unit_key, data, updated_at, deleted, rev).
import json, random, string, sys

random.seed(7)
USERS = ["00000000-0000-0000-0000-00000000000a", "00000000-0000-0000-0000-00000000000b"]
# (titles, entries, lo, hi) from the live histogram
BUCKETS = [(621, 621, 1, 1), (172, 477, 2, 4), (110, 808, 5, 10), (145, 2514, 11, 25), (170, 6384, 26, 50),
           (154, 11212, 51, 100), (99, 13750, 101, 199), (56, 16067, 201, 482)]
sizes = []
for titles, entries, lo, hi in BUCKETS:
    s = [random.randint(lo, hi) for _ in range(titles)]
    # nudge to the bucket total
    while sum(s) != entries:
        i = random.randrange(titles)
        if sum(s) < entries and s[i] < hi: s[i] += 1
        elif sum(s) > entries and s[i] > lo: s[i] -= 1
    sizes += s
sizes += [884, 520, 1733, 1093]
random.shuffle(sizes)

WORDS = ("the of a in to and my is no hero sword demon king world return level up academy villainess "
         "reincarnated tower dungeon solo shadow god dragon princess master martial blade sky moon night "
         "star love school magic legendary regressor system hunter beast empress saint duke").split()
SITES = ["mangadex", "comick", "asura", "flame", "reaper", "manganato", "mangapark", "bato", "mangasee", "toonily"]

def slug(n):
    return "-".join(random.choice(WORDS) for _ in range(n))

def rid(n, alphabet=string.ascii_lowercase + string.digits):
    return "".join(random.choice(alphabet) for _ in range(n))

def chapter_keys(style, turl, n):
    keys = []
    host = random.choice(SITES)
    s2 = slug(random.randint(2, 5))
    base = random.randint(1000, 999999)
    for i in range(1, n + 1):
        if style == 0:   keys.append(f"{turl}c{i}/{random.randint(1, 3)}.html")
        elif style == 1: keys.append(f"{turl}-chapter-{i}")
        elif style == 2: keys.append(f"{turl}/chapter-{i}")
        elif style == 3: keys.append(f"https://{host}.com/manga/{s2}/chapter-{i}/?style=list")
        elif style == 4: keys.append(f"{turl}/{base + i * random.randint(1, 9)}-chapter-{i}-eng")
        elif style == 5: keys.append(f"/chapter/{rid(30)}")
        else:            keys.append(f"manga/{rid(6)}{i}-{s2}/{base + i}-chapter-{i}")
    return ["ch:" + k for k in keys]

STYLES = [0] * 25 + [1] * 12 + [2] * 8 + [3] * 15 + [4] * 4 + [5] * 6 + [6] * 30
rows = []
t0 = 1_760_000_000_000  # ms
for ti, n in enumerate(sizes):
    user = USERS[0] if random.random() < 0.55 else USERS[1]
    src = random.choice([str(random.randint(10**17, 10**19)) for _ in range(72)][:72])
    turl = f"/manga/{slug(random.randint(2, 4))}-{rid(5)}"
    item = f"manga:{src}:{turl}"
    keys = chapter_keys(random.choice(STYLES), turl, n)
    batches = 1 if random.random() < 0.6 else random.randint(2, 25)
    stamps = sorted(t0 + random.randint(0, 40_000_000_000) for _ in range(batches))
    for i, k in enumerate(keys, 1):
        num = i if random.random() < 0.5 else float(i) if random.random() < 0.9 else i + 0.5
        name = f"Chapter {num}" if random.random() < 0.51 else f"Vol.{1 + i // 10} Ch.{i} - {slug(random.randint(1, 3)).title()}"
        d = {"read": random.random() < 0.98, "last_page": 0 if random.random() < 0.6 else random.randint(1, 45),
             "chapter_number": num, "name": name}
        ts = random.choice(stamps)
        if random.random() < 0.59:
            d["read_at"] = ts - random.randint(0, 5_000_000)
        rows.append([user, item, k, d, ts])
# 39 episodes over a few media titles
for m in range(6):
    user = USERS[m % 2]
    item = f"media:{random.randint(10**17, 10**19)}:/anime/{slug(3)}"
    for e in range(1, 8 if m < 3 else 7):
        if len([r for r in rows if r[2].startswith("ep:")]) >= 39: break
        ts = t0 + random.randint(0, 40_000_000_000)
        d = {"watched": random.random() < 0.7, "position_ms": random.randint(0, 1_400_000), "duration_ms": 1_440_000,
             "episode_number": float(e), "season": 1, "name": f"Episode {e}"}
        if random.random() < 0.6: d["seen_at"] = ts
        rows.append([user, item, f"ep:1:{e}", d, ts])

# Revs: a first sync pushes titles in order; ~40% of titles later get some entries re-pushed (later revs).
rev = 1000
order = list(range(len(rows)))
for i in order:
    rev += 1
    rows[i].append(rev)
by_title = {}
for r in rows: by_title.setdefault((r[0], r[1]), []).append(r)
for (u, it), rs in by_title.items():
    if random.random() < 0.4:
        for r in random.sample(rs, max(1, len(rs) // random.randint(2, 6))):
            rev += random.randint(1, 40)
            r[5] = rev
            r[4] += random.randint(1, 1_000_000)
revs = [r[5] for r in rows]
assert len(set(revs)) == len(revs)
out = sys.stdout
for u, it, k, d, ts, rv in rows:
    from datetime import datetime, timezone
    iso = datetime.fromtimestamp(ts / 1000, tz=timezone.utc).isoformat(timespec="milliseconds")
    out.write("\t".join([u, it, k, json.dumps(d).replace("\\", "\\\\"), iso, "f", str(rv)]) + "\n")
print(len(rows), len(by_title), max(revs), file=sys.stderr)
