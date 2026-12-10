# Notes for AI assistants

This repository turns a person's pet into a desktop pet for macOS and Windows. When someone asks you to help them make their own pet, follow [`prompts/README.md`](prompts/README.md):

1. **Photos stay private.** Ask for a few clear photos of the animal alone. Keep them outside the repository and never commit them. Say before anything is sent to a cloud image service that the service will process them.
2. **Identity first.** Write the short `PET` description together with the person: species, build, face, eye colour, coat colours and pattern, asymmetric markings *with their side*, anything unusual (missing tail, a pouch, a limp). Get their confirmation.
3. **Reference sheet, then one strip at a time.** Give the person each prompt from `prompts/README.md` with `PET` filled in. If you can generate images yourself with reference photos, do so; otherwise they generate them and bring them back.
4. **Check every image before moving on.** Count the legs (AI image models often draw three or five), compare the face and markings with the photos, check that frames are separated by white space and face right where required. Ask for a specific fix rather than "try again".
5. **Build and review.** Run `python3 tools/make_pet.py <folder>`, look at `build/previews/overview.png` and the GIFs, adjust `"scale"` in `pet.json` if a pose is out of proportion, and show the person the GIFs.
6. **Install.** macOS needs a Mac with Xcode Command Line Tools: run the command the tool prints, then open the app. Windows: copy `build/windows` to the PC and double-click `build.bat`.

`seated.png` and `walk.png` are required; everything else is optional and the app adapts to what is there. Do not copy Luna's artwork as a base for someone else's pet.

## Code map

- `app/Sources` — macOS app (Swift). `main.swift` has the interaction layer: petting, carrying, window perching (`WindowScanner` in `Interaction.swift`), jumps and falls, the extra tricks (`play(...)`) and attention seeking.
- `windows/Luna.cs` — the Windows app (WPF, C# 5 so it builds with the compiler in .NET Framework 4). It loads `pet/` (or `luna/`) next to the exe.
- `tools/make_pet.py` — strips → runtime; `tools/validate_runtime.py` — checks a runtime folder.
- `characters/luna` — Luna's finished runtime; `characters/behavior-template.json` — default behavior settings.
