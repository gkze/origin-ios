# Vendored agent skills

Third-party skills are copied verbatim at a pinned commit. Each folder keeps the upstream `LICENSE`.
To update one, re-copy `SKILL.md` and `references/` from the new commit and change its row here.

| Skill folder | Upstream repo | Pinned commit | Upstream path | License |
| --- | --- | --- | --- | --- |
| `swiftui-pro` | [twostraws/SwiftUI-Agent-Skill](https://github.com/twostraws/SwiftUI-Agent-Skill) | `f2920b63995263f57b3e198674e89a602efba6d2` | `swiftui-pro/` | MIT (Paul Hudson) |
| `swift-concurrency` | [AvdLee/Swift-Concurrency-Agent-Skill](https://github.com/AvdLee/Swift-Concurrency-Agent-Skill) | `3b1580d8398e0b5408b3bf0bada0e941a1cfc642` | `skills/swift-concurrency/` | MIT (Antoine van der Lee) |
| `swift-testing-pro` | [twostraws/Swift-Testing-Agent-Skill](https://github.com/twostraws/Swift-Testing-Agent-Skill) | `2d6bba14a3c8bf3694f218b92fffe617c41ae43e` | `swift-testing-pro/` | MIT (Paul Hudson) |
| `swiftui-expert-skill` | [AvdLee/SwiftUI-Agent-Skill](https://github.com/AvdLee/SwiftUI-Agent-Skill) | `62bd760f005093d1e2e4de5db156e456a5f96400` | `skills/swiftui-expert-skill/` | MIT (Antoine van der Lee) |
| `xtool-build` | this repo | n/a | n/a | this repo's license |

## What was left out

Only `SKILL.md`, `references/` and `LICENSE` were copied. Not vendored:

- `agents/openai.yaml`, `assets/` (icons, logos), and plugin manifests: not used by Cursor.
- `swiftui-expert-skill/scripts/` (`record_trace.py`, `analyze_trace.py`, `instruments_parser/`): they drive
  `xcrun xctrace` (Instruments) and run only on a Mac with Xcode. The skill's "trace recording/analysis"
  steps refer to them; skip those steps on the Linux build box, or run them from an upstream checkout on
  a Mac.
- `swift-testing-pro/skills/swift-testing-pro/SKILL.md`: the upstream plugin-packaging copy; the
  top-level `swift-testing-pro/SKILL.md` is used instead.
