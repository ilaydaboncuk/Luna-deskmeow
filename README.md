# Luna Deskmeow 🐱

Luna is a grey British Shorthair who now lives on the desktop: she sleeps belly-up, loafs, grooms, kneads, chases your pointer, climbs onto your windows and comes to ask for attention while you work.

Luna, masaüstünde yaşayan gri bir British Shorthair: sırtüstü uyur, ekmek gibi oturur, yalanır, yoğurur, imleci kovalar, pencerelerinin üstüne çıkar ve sen çalışırken ilgi istemeye gelir.

![Luna walking](docs/luna-walk-preview.gif)

| | |
|---|---|
| ![Sleep](docs/luna-sleep-preview-v2.gif) | ![Loaf](docs/luna-loaf-preview.gif) |
| ![Petting](docs/luna-pet-preview.gif) | ![Jump](docs/luna-jump-preview.gif) |

## What she does / Neler yapar

| You do | Luna does |
|---|---|
| Click her | Wakes up, or reacts to being petted |
| Drag her | Dangles, then lands on the nearest window edge or the floor |
| Stroke her with the pointer | Rubs her cheek against it; sometimes shows her belly |
| Rest the pointer on her | Slow-blinks at you ("I love you" in cat) |
| Leave the pointer near her | Crouches, wiggles and pounces on it |
| Type for a while | Climbs onto your window, comes to your pointer and asks for attention |
| Nothing | Walks, loafs, sleeps belly-up, stretches, yawns, grooms, kneads, explores windows |

## macOS

Requires macOS 13+, Xcode Command Line Tools and Python 3.

```sh
./build-luna.sh
open build/DeskLoaf-luna.app
```

To keep it: `ditto build/DeskLoaf-luna.app /Applications/DeskLoaf-luna.app`, then add it under System Settings → General → Login Items.

## Windows

Open the `windows` folder (it already contains Luna in `windows/luna`) and double-click `build.bat`. It uses the C# compiler that ships with Windows (.NET Framework 4); nothing else to install. See `windows/BENIOKU.txt`.

## Credits

Built on [DeskLoaf](https://github.com/freakme83/deskloaf) (MIT). The macOS app code here is a modified DeskLoaf with petting, carrying, window perching and extra cat behaviors; the Windows app is a new WPF port. DeskLoaf's demo cat Yoko is not included (its artwork has its own license); Luna's artwork was made for this project from photos of the real Luna.
