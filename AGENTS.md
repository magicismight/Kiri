# AGENTS.md

## Module boundaries

- Trace the user action to the module that owns the decision. Keep each rule and
  its state together, close to the feature that uses them.
- Keep UI details out of shared logic. Extract shared code when multiple callers need it.

## Code comments

- Write comments in English as if the current code is the only version a reader will see.
  Never mention this session, prior attempts, or the editing process.
- Explain why a non-obvious constraint or business rule matters. Delete comments
  that restate the code and improve the names instead.
- Avoid using comments as section separators.

## Documentation

- Write in English and describe the current behavior. Leave out work logs,
  implementation history and discarded approaches.
- Keep instructions focused on what the reader needs to do and why. Update the
  existing explanation when behavior changes and remove obsolete guidance.

## UI copy and localization

Never use UI text for logic or tests. Use explicit state, typed actions or stable IDs.

Read and follow the [copywriting guidelines](.agents/skills/copywriting/SKILL.md)
when writing, translating or reviewing interface text, including tooltips,
permission prompts, errors and VoiceOver labels. Check long translations and
right-to-left layouts in the running app.
