# Refreshing the live fixtures

`Core/Tests/MastodonAPITests/Fixtures/live-*` are real API responses with every
person, text, server, hashtag and link path replaced. To refresh them from your
own account (read-only token):

1. Put the account's credentials in the environment of one command only:
   `FEDIVOX_CREDS='{"instance": "https://your.server", "access_token": "..."}'`.
2. `python -I capture.py <raw-folder>`. Keep `<raw-folder>` outside the repo:
   it holds real data.
3. `python -I anonymize.py <raw-folder> Core/Tests/MastodonAPITests/Fixtures <your.server>`
4. `python -I leakcheck.py <raw-folder> Core/Tests/MastodonAPITests/Fixtures <your-handle> <other-words>`
   lists every real handle, name or server still present. Read a sample of the
   output yourself too, then delete `<raw-folder>`.

Strings are rewritten unless their key is structural (ids, dates, enum values);
see `SAFE_KEYS` in `anonymize.py`.
