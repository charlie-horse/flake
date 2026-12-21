# Open WebUI

Terms and the list of apps: [README.md](README.md).

Log in with the local form or **Continue with authentik** (members of the
authentik group `local-ai`). New SSO users get the instance's default
role; roles are never taken from authentik.

The Secret `open-webui/open-webui-secrets`:
`WEBUI_SECRET_KEY` (changing it logs everyone out) and
`OAUTH_CLIENT_SECRET` (authentik's generated secret for the provider
`open-webui`). After a change:
`kubectl -n open-webui rollout restart deploy/open-webui`.

Document search uses bge-m3 embeddings from c4130
([c4130-vllm.md](../../hosts/c4130-vllm.md#bge-m3-embeddings)). Open WebUI
reads its settings from env only for keys its database doesn't hold yet,
so after the first start a changed env setting does nothing. To change
one, as an admin: **Admin Panel → Settings → Documents**. For bge-m3:

- Embedding Model Engine: **OpenAI**.
- API Base URL: the `embeddingUrl` in `components/apps/open-webui.nix`.
- API Key: `none`.
- Embedding Model: `bge-m3`. Embedding Batch Size: `16`.
- Turn off **Bypass Embedding and Retrieval**.

Save. After a change of embedding model, press **Reindex Knowledge Base
Vectors** on the same page.
