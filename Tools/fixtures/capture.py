# Downloads raw API responses for fixtures. Token comes from the environment only.
import json, os, sys, urllib.request
out = sys.argv[1]
creds = json.loads(os.environ["FEDIVOX_CREDS"])
base, token = creds["instance"].rstrip("/"), creds["access_token"]

def get(path):
    req = urllib.request.Request(base + path, headers={"Authorization": "Bearer " + token, "Accept": "application/json", "User-Agent": "Fedivox-dev/0.1"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.loads(r.read()), r.headers.get("Link")

def save(name, data, link=None):
    json.dump({"link": link, "body": data}, open(os.path.join(out, name + ".json"), "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    print(name, "items" if isinstance(data, list) else "object", len(data) if isinstance(data, list) else "", "link" if link else "")

me, _ = get("/api/v1/accounts/verify_credentials"); save("verify_credentials", me)
home, link = get("/api/v1/timelines/home?limit=40"); save("home", home, link)
notes, link = get("/api/v1/notifications?limit=40"); save("notifications", notes, link)
inst, _ = get("/api/v2/instance"); save("instance", inst)
# A post that is part of a thread, preferably with both ancestors and replies.
candidates = sorted(home, key=lambda s: (bool((s.get("reblog") or s).get("in_reply_to_id")) + ((s.get("reblog") or s).get("replies_count", 0) > 0)), reverse=True)
target = (candidates[0].get("reblog") or candidates[0])["id"]
status, _ = get(f"/api/v1/statuses/{target}"); save("status", status)
ctx, _ = get(f"/api/v1/statuses/{target}/context"); save("context", ctx)
print("kinds:", sorted({n["type"] for n in notes}), "boosts:", sum(1 for s in home if s.get("reblog")), "quotes:", sum(1 for s in home if (s.get("reblog") or s).get("quote")), "polls:", sum(1 for s in home if (s.get("reblog") or s).get("poll")), "media:", sum(len((s.get("reblog") or s)["media_attachments"]) for s in home), "cw:", sum(1 for s in home if (s.get("reblog") or s)["spoiler_text"]), "context:", len(ctx["ancestors"]), len(ctx["descendants"]))
