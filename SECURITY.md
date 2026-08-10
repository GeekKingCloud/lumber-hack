# Security

lumber-hack is a local CLI that reads project context, writes `.lumber-hack/`
run artifacts, and calls configured coding-agent and ticket-manager adapters.

Do not store secrets, credentials, API keys, tokens, private keys, customer data,
or confidential planning material in run artifacts, prompts, adapter configs, or
ticket text unless you are prepared for local tools and adapters to read it.

If you find a bug that could cause unsafe shell execution, writes outside
`.lumber-hack/`, unsafe install/update behavior, unsafe adapter execution,
terminal escape injection, prompt/log exposure of local data, or credential
leakage, please use GitHub's private vulnerability reporting for this repository
if it is available.

If private reporting is not available, open a regular issue with only a short
summary and ask for a private contact before sharing exploit details, local
paths, secrets, logs, generated prompts, or proof-of-concept commands.

For ordinary crashes, bad output, validation errors, or workflow bugs, open a
regular issue.
