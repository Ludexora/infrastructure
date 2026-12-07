# External LLM privacy boundary

Questions, retrieved legal excerpts, case-law text, and limited conversation context can be sent to the configured Groq, Gemini, or Anthropic API. Do not submit privileged, confidential, personal, or client-identifying material unless the selected provider contract and data controls have been approved. Provider retention, training, regional processing, breach notification, and deletion terms remain an operational/legal review item.

Application logs intentionally avoid prompts and credentials, but upstream provider telemetry is outside this stack. Use separate least-privilege API keys, provider-side retention controls where available, key rotation, and an incident revocation procedure.
