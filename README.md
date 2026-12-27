# iOS menu dylib (UI only)

A clean-room, iOS-native recreation of a dark/green tabbed overlay menu,
inspired by the layout of desktop menu UIs. It is not a copy of any
existing project's code or assets: the reference project is Windows
Direct3D 11 code and cannot run on iOS, so this is a fresh UIKit
implementation with the same visual language.

- `Menu.m` — the whole menu: draggable panel, left tab column, toggles
  and sliders with local state, floating show/hide button.
- `.github/workflows/build.yml` — GitHub Actions build on Ubuntu with
  clang + lld + an iOS SDK, producing `MenuDylib.dylib` (arm64).

UI only: controls keep local state. There are no hooks, no memory
access, no network calls and no game features.
