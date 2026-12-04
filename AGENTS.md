# Agents — ios

This repo is `packages/ios` in the monorepo. Linux cannot compile Swift.

- Merging needs explicit human permission.
- File bugs in [intent-hq/ios](https://github.com/intent-hq/ios/issues) with labels `component:ios,agent-filed`; search first and link duplicates.
- UI PRs attach screenshots with `gh --attach` in a Markdown table; never commit screenshots.
- Releases: each upload raises `MARKETING_VERSION` and uses a build number above every known upload (check App Store Connect, including in-flight builds); ask when unclear. Upload and release stay human-controlled.
