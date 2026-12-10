# Make your own desk pet

> **Not technical?** You don't need this page. Follow the short steps in the main [README](../README.md#make-your-own-pet-no-coding-needed): attach this project and your photos to an AI chat, paste the starter message, and the AI uses this page for you.

Turn your own **cat or dog** into a desktop pet like Luna (other four-legged pets like rabbits or ferrets work too; birds and reptiles are experimental). Got a cat *and* a dog? Make both: see [Two pets](#two-pets-or-more). You need:

- a few clear photos of your pet,
- an AI image generator that accepts reference images (for example ChatGPT or Gemini),
- this repository, and Python 3 with `pillow numpy scipy` (`python3 -m pip install pillow numpy scipy`).

The work is three steps: **describe your pet → generate the images → run one command.** Generating and checking the images is the slow part; processing takes seconds.

---

## 1. Set up a folder

```
my-pet/
  pet.json
  strips/          ← the images you generate go here, with exactly these names
```

`pet.json`:

```json
{
  "name": "Mochi",
  "species": "cat",
  "startAsleep": true,
  "exploreWindows": true
}
```

`species` is `"cat"` or `"dog"` (use `"cat"` for other small animals). `id` is optional; it is made from the name. Keep your photos **outside** this repository.

## 2. Write a short description of your pet

Look at your photos and write two or three sentences. This `PET` text goes into every prompt below. Example:

> PET = a chunky grey British Shorthair female with very full cheeks, large round yellow-green eyes, a silver-grey tabby coat with warm beige tones on the chest, muzzle and belly, a dark "M" on the forehead, a ringed tail with a dark tip, and a soft primordial pouch under the lower belly

Mention anything that makes your pet *yours*: a torn ear, a short tail, one white paw (and **which side** it is on), odd eye colours.

## 3. Generate the images

Work in **one chat** of your image generator so it remembers your pet. Upload 3–6 photos where your pet is alone and clearly visible, then go through the prompts **in order**. Check each result before moving on: right number of legs, same face, same markings. If something is wrong, say exactly what (e.g. "she has five paws, remove the extra leg in the middle") and regenerate.

Save each result as a PNG in `my-pet/strips/` with the file name shown.

### Rules that apply to every strip

Already included in the prompts, but worth knowing: plain **pure white** background, frames in **one row** with **white space between them** (the tool cuts them apart there), no text or shadows, same size and ground line in every frame, side views facing **right**.

**White or very light pet?** A white background would blend into the fur. Add this sentence to every prompt: *"Use a plain solid bright green background (#00C000) instead of white."* The tool detects the background colour by itself.

Pictures can be PNG, JPG or WEBP; the file name just has to match (`walk.png`, `Walk.jpg` and `walk.webp` all work).

---

### 0. Reference sheet (not used by the tool, but every later prompt refers to it)

```text
Using the attached photos of my pet as the identity reference, create a clean pixel-art character reference sheet of PET. Match the real animal's face, proportions, colours and markings as closely as possible; it must be recognisable as this individual, not a generic animal. Detailed 16-bit pixel art, crisp hard pixel edges, one consistent pixel scale, plain pure white background, no text, labels, props, shadows or other animals. Five poses in one row, same size, same ground line, clearly separated: 1. front view sitting upright; 2. three-quarter front view sitting, facing right; 3. full side view standing, facing right, all four legs visible; 4. side view lying down facing right, head up (a cat: loaf with paws tucked under; a dog: front legs stretched forward like a sphinx); 5. side view mid-walk step facing right.
```

If it does not look like your pet yet, give one-sentence feedback ("the face is too round", "she is chunkier") until it does. Every later prompt says "the reference sheet": keep using this same chat.

### 1. `seated.png` — sitting and blinking (required, 4 frames)

```text
Using my pet exactly as in the reference sheet, create a 4-frame sprite strip for a "seated idle blink". 4 frames in ONE horizontal row with white space between them, plain pure white background, no text or shadows, one animal per frame. Pose identical in all frames: sitting upright in three-quarter front view facing slightly right (like pose 2), tail resting naturally, same position, size and ground line. Only the eyelids change: 1. eyes open, calm; 2. eyes half closed; 3. eyes closed; 4. eyes half open. Do not redesign, recolour, move or resize.
```

### 2. `walk.png` — walking (required, 6 frames)

```text
Using my pet exactly as in the reference sheet, create a 6-frame sprite strip of a looping WALK CYCLE, full side view, facing and walking to the RIGHT. 6 frames in ONE row with white space between them, plain pure white background, no text, shadows or ground line. A calm, natural walk; frame 6 flows back into frame 1; diagonal gait; paws on the ground rest on the same line in every frame. Keep the head, face, eyes open, body size, markings and tail position identical; only the legs (and a tiny tail sway) change. Exactly four legs.
```

### 3. `sleep.png` — lying down to sleep (6 frames)

```text
Using my pet exactly as in the reference sheet, create a 6-frame sprite strip of going from SITTING to SLEEPING. 6 frames in ONE row with white space between them, plain pure white background, no text, shadows or bedding, same ground line, same size. Side view, head toward the right: 1. sitting upright like pose 2, eyes open; 2. lowering the front; 3. lying on the side; 4. starting to settle; 5. almost asleep; 6. asleep in my pet's favourite sleeping position, eyes closed, peaceful. Exactly four legs in every frame.
```

Optional `sleep-pose.png` (1 frame): if the last sleeping frame is not right, generate it alone and it will replace frame 6.

```text
Redraw only the sleeping pose as a single image, strict SIDE VIEW as if the camera is at floor level, so it works for a desktop pet standing on a ground line. Same character, colours, pixel-art style and scale, plain pure white background. Exactly four legs, each attached at the shoulder or hip.
```

### 4. `loaf.png` — loafing (8 frames) · *dogs: see [Dogs](#dogs)*

```text
Using my pet exactly as in the reference sheet and the seated strip, create an 8-frame sprite strip of going from SITTING into a LOAF pose. Three-quarter view facing slightly right. 8 frames in ONE row with white space between them, plain pure white background, no text or shadows, same ground line, same size. 1. sitting like the seated reference; 2–5. lowering the chest and tucking the paws in, step by step; 6. full loaf: compact bread-loaf shape, all paws tucked under, head up, eyes open; 7. same as 6, eyes half closed; 8. same as 6, eyes closed. Frames 6, 7 and 8 must be identical except for the eyelids.
```

### 5. `stretch.png` — stretching (8 frames)

```text
Using my pet exactly as in the reference sheet, create an 8-frame sprite strip of a big STRETCH, full side view facing RIGHT. 8 frames in ONE row with white space between them, plain pure white background, no text or shadows, same ground line, same size. 1. sitting upright; 2. standing up; 3. walking the front paws forward; 4. classic stretch: front legs far forward, chest low, bottom and tail high, eyes half closed; 5. deepest stretch, eyes closed; 6. starting to rise; 7. standing; 8. sitting again like frame 1. Exactly four legs in every frame.
```

### 6. `yawn.png` — yawning (6 frames)

```text
Using my pet exactly as in the reference sheet and the seated strip (same seated pose and size), create a 6-frame sprite strip of YAWNING while sitting. 6 frames in ONE row with white space between them, plain pure white background, no text or shadows. Body, paws and tail stay exactly the same; only the head changes: 1. neutral; 2. eyes closing, mouth opening; 3. head tilted back, mouth opening wide; 4. big wide-open yawn, tongue and small fangs visible, eyes shut; 5. mouth closing, little lick; 6. neutral like frame 1.
```

### 7. `pet.png` — reaction to a click (6 frames)

```text
Using my pet exactly as in the reference sheet and the seated strip (same seated pose and size), create a 6-frame sprite strip of REACTING TO BEING PETTED while sitting. 6 frames in ONE row with white space between them, plain pure white background, no text, shadows, hands or hearts. Body, paws and tail stay exactly the same; only head, ears and eyes change: 1. neutral; 2. surprised, eyes wide, ears up; 3. head tilted up as if pushing into a hand; 4. eyes squeezed into happy slits; 5. same, ears relaxed back; 6. neutral like frame 1.
```

### 8. `jump.png` — jumping onto windows (6 frames)

```text
Using my pet exactly as in the reference sheet, create a 6-frame sprite strip of JUMPING, full side view facing RIGHT. 6 frames in ONE row with white space between them, plain pure white background, no text, shadows, ground or motion lines, same size, each pose centred in its cell. 1. crouched, hind legs loaded, looking up; 2. pushing off; 3. in the air, body stretched diagonally upward, front paws reaching; 4. top of the jump, front legs reaching down to land; 5. landing, front paws first; 6. landed, standing on all four paws. Exactly four legs in every frame.
```

### 9. `held.png` — being carried (4 frames)

```text
Using my pet exactly as in the reference sheet, create a 4-frame sprite strip of BEING PICKED UP AND HELD by an invisible hand under the front legs (do NOT draw the hand). 4 frames in ONE row with white space between them, plain pure white background, no text or shadows. Front view, body hanging vertically, front legs held out at shoulder height, belly visible, hind legs and tail dangling, calm slightly surprised face. Head and upper body stay in the same place; only the hind legs and tail sway: 1. straight down; 2. swinging left; 3. straight down; 4. swinging right. Exactly four legs.
```

### 10. `cheek-rub.png` — rubbing against the pointer (6 frames) · *dogs: see [Dogs](#dogs)*

```text
Using my pet exactly as in the reference sheet and the seated strip (same seated pose and size), create a 6-frame sprite strip of RUBBING ITS CHEEK affectionately against something just to its right (do not draw the object). 6 frames in ONE row with white space between them, plain pure white background, no text or shadows. Body and tail stay the same; only the head and neck move: 1. neutral; 2. leaning the head right, eyes half closed; 3. pressing the cheek sideways, eyes closed, blissful; 4. sliding the cheek along, chin up; 5. head turning back, content; 6. neutral like frame 1.
```

### 11. `groom.png` — washing (8 frames) · *dogs: see [Dogs](#dogs)*

```text
Using my pet exactly as in the reference sheet and the seated strip (same seated pose and size), create an 8-frame sprite strip of GROOMING while sitting. 8 frames in ONE row with white space between them, plain pure white background, no text or shadows. Hind legs and tail stay the same: 1. neutral; 2. lifting the right front paw to the mouth; 3. licking the paw, small tongue visible, eyes closed; 4. licking again; 5. wiping the paw over the cheek and ear; 6. wiping again; 7. lowering the paw; 8. neutral like frame 1. Exactly four legs.
```

### 12. `knead.png` — kneading (6 frames) · *dogs: see [Dogs](#dogs)*

```text
Using my pet exactly as in the reference sheet, create a 6-frame looping sprite strip of KNEADING ("making biscuits"), full side view facing RIGHT, standing with the chest a little low. 6 frames in ONE row with white space between them, plain pure white background, no text, shadows or blanket. Body, head and tail stay in the same place, eyes half closed, blissful; only the front paws push down alternately: 1. left paw down, right lifted; 2. both mid-way; 3. right paw down, left lifted; 4. both mid-way; 5. same as 1; 6. same as 3. Exactly four legs.
```

### 13. `hunt.png` — getting ready to pounce (4 frames) · *dogs: see [Dogs](#dogs)*

```text
Using my pet exactly as in the reference sheet, create a 4-frame looping sprite strip of a HUNTING CROUCH ready to pounce, full side view facing RIGHT. 4 frames in ONE row with white space between them, plain pure white background, no text or shadows. Body low, front paws forward, eyes wide and focused, ears forward, hind end slightly raised. Head and front body stay still; only the hind end and tail wiggle: 1. centred; 2. shifted left; 3. centred; 4. shifted right. Exactly four legs.
```

### 14. `belly-up.png` — showing the belly (4 frames)

```text
Using my pet exactly as in the reference sheet, create a 4-frame looping sprite strip of being AWAKE AND PLAYFUL ON ITS BACK showing the belly, side view, head on the right. 4 frames in ONE row with white space between them, plain pure white background, no text or shadows. Eyes open, looking at the viewer, front paws curled near the chest, hind paws relaxed in the air: 1. as described; 2. front paws curled more, wiggling left; 3. same as 1; 4. hind paws stretching, wiggling right. Exactly four legs, attached correctly.
```

---

## Dogs

Dogs use the same file names, so the app knows when to play them, but five of them show dog behavior instead of cat behavior. Set `"species": "dog"` in `pet.json`, use prompts 0–3, 5–9 and 14 as written, and use these instead of 4, 10, 11, 12 and 13:

**`loaf.png` — lying down like a sphinx (8 frames)**
```text
Using my dog exactly as in the reference sheet and the seated strip, create an 8-frame sprite strip of going from SITTING to LYING DOWN in a relaxed "down" (sphinx) position. Three-quarter view facing slightly right. 8 frames in ONE row with white space between them, plain pure white background, no text or shadows, same ground line, same size. 1. sitting like the seated reference; 2–5. sliding the front legs forward and lowering the body, step by step; 6. lying down, front legs stretched forward, head up, eyes open; 7. same as 6, eyes half closed; 8. same as 6, eyes closed. Frames 6, 7 and 8 must be identical except for the eyelids. Exactly four legs.
```

**`cheek-rub.png` — leaning in for affection (6 frames)**
```text
Using my dog exactly as in the reference sheet and the seated strip (same seated pose and size), create a 6-frame sprite strip of LEANING IN AFFECTIONATELY toward something just to its right (do not draw the object). 6 frames in ONE row with white space between them, plain pure white background, no text or shadows. Body and tail stay the same; only the head and neck move: 1. neutral; 2. leaning the head right, eyes soft; 3. nuzzling sideways, eyes closed, ears relaxed back; 4. a little lick, tongue out, happy; 5. head coming back, content; 6. neutral like frame 1.
```

**`groom.png` — shaking the head (8 frames)**
```text
Using my dog exactly as in the reference sheet and the seated strip (same seated pose and size), create an 8-frame sprite strip of a HEAD SHAKE while sitting. 8 frames in ONE row with white space between them, plain pure white background, no text, shadows or motion lines. Body, legs and tail stay the same; only the head and ears move: 1. neutral; 2. head turning left, ears swinging out; 3. head turning right, ears flapping; 4. head left again; 5. head right; 6. slowing down, ears settling; 7. ears settled, a little satisfied look; 8. neutral like frame 1. Exactly four legs.
```

**`knead.png` — wagging the tail (6 frames)**
```text
Using my dog exactly as in the reference sheet, create a 6-frame looping sprite strip of HAPPY TAIL WAGGING, full side view facing RIGHT, standing on all four paws. 6 frames in ONE row with white space between them, plain pure white background, no text, shadows or motion lines. Head, body and legs stay exactly the same, mouth slightly open in a happy smile; only the tail moves: 1. tail up and left; 2. tail up centre; 3. tail up and right; 4. tail up centre; 5. same as 1; 6. same as 3. Exactly four legs.
```

**`hunt.png` — play bow (4 frames)**
```text
Using my dog exactly as in the reference sheet, create a 4-frame looping sprite strip of a PLAY BOW, full side view facing RIGHT. 4 frames in ONE row with white space between them, plain pure white background, no text or shadows. Front legs stretched forward on the ground and chest low, bottom high, eyes bright and excited, mouth open. Head and front legs stay still; only the hind end and tail wiggle: 1. centred, tail up; 2. shifted left, tail wagging; 3. centred; 4. shifted right, tail wagging. Exactly four legs.
```

In the app's **Tricks** menu these still appear as Loaf, Cheek Rub, Groom, Knead and the pointer chase, but your dog will lie down, nuzzle, shake its head, wag and play-bow.

## Two pets (or more)

Make a separate folder for each animal (`my-cat/`, `my-dog/`), each with its own `pet.json` and pictures, and run the tool once for each. You get one zip per pet. Install both: they live side by side on the same desktop, each with its own menu (Mac) or tray icon (Windows), and you can show, hide or quit them separately. Give them different names.

---

## 4. Build

From the repository folder:

```sh
python3 tools/make_pet.py my-pet/
```

It cuts the frames apart, removes the white background, lines the frames up, stops the fur from flickering, scales every animation to the same size, mirrors the side views for walking left, and writes:

- `my-pet/build/<Name>-desk-pet.zip` — **the finished pet, ready to share.** Inside: `Windows/` (double-click `build.bat`), `Mac/` (double-click `Install on Mac.command`), `Previews/` and `START HERE.txt`.
- `my-pet/build/previews/` — a GIF for every animation and `overview.png` with every pose side by side. **Look at these.** If a pose looks too big or small next to the others, add a `"scale"` entry to `pet.json`, e.g. `"scale": {"hunt": 0.6, "held": 1.2}` (values are relative to the sitting height; defaults: walk 1.0, jump 1.0, knead 0.95, hunt 0.68, belly-up 0.71, held 1.37, sleep-pose 0.54).

If the tool says it can't find the right number of frames, the frames in that image touch each other: regenerate it and ask for more white space between the frames.

## Using an AI assistant

You can hand this whole process to an assistant such as Claude: point it at this repository and ask it to follow `prompts/README.md` with your photos. It should write the `PET` description with you, give you each prompt, check every image you bring back (legs, face, markings), and run `tools/make_pet.py` at the end. See also [`AGENTS.md`](../AGENTS.md).
