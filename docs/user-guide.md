# Using the dog screen

This screen sits in your home and tells you whether next door's dogs are outside. It also lets
you ask them to bring their dogs in, and tells them when you let your own dogs out.

## The main screen

![Main screen](screens/main-inside.png)

The big card at the top shows next door's dogs:

| Card | Meaning |
|---|---|
| Inside (green) | Safe to let yours out. |
| Outside (orange) | Their dogs are out. Wait, or ask them to bring them in. |
| Possibly Outside (yellow) | They may be in the backyard. |

The two tiles below the card are your buttons.

### Ask them to bring dogs in

When next door's dogs are outside or possibly outside, the left tile reads "Ask them to bring
dogs in". Tap it once. Next door gets the request on their phone and the tile changes to
"Asked · waiting". When they reply it reads "Asked · they're on it". If nobody answers, the
request clears itself after a few minutes and you can ask again.

When their dogs are inside, the tile reads "No need to ask" and does nothing.

![Asked, waiting](screens/main-asked-waiting.png)

### Your dogs

The right tile is for your own dogs. Tap "Letting out" when you let them out; next door sees
that your dogs are out. Tap "Back in" when they come inside.

If you forget to tap Back in, the screen does it for you. It counts down ("Auto back in 10:37"),
then shows your dogs as "maybe out" for a few minutes before switching back to inside. You can
set the countdown under Settings › Dogs.

This button works even when the screen has lost its connection.

### When next door asks you

If next door asks you to bring your dogs in, the card turns blue and reads "Bring yours in?".
The screen lights up and chimes until you answer. The clock in the top corner is replaced by
"Chiming · 1 min" (or whatever repeat you chose).

1. Tap On it. The chime stops and next door is told you're on your way.
2. Bring your dogs inside and tap Back in.

![Bring yours in](screens/main-bring-in.png)

## When the screen can't connect

If the card reads "No connection", the screen can't reach next door. The row of dots under the
message shows which part is down; the orange dot is the problem.

| Orange dot | What to try |
|---|---|
| Wi-Fi | The screen isn't on your Wi-Fi. Check your router, or go to Settings › Wi-Fi. |
| Secure link | Your Wi-Fi works but the link to next door doesn't. Usually it comes back on its own. |
| Next door | Next door's system isn't answering. Wait, or let them know. |

![No connection](screens/main-offline-wifi.png)

While offline you can still tap Letting out, Back in and On it. Asking next door to bring their
dogs in needs a connection.

## Screen dimming and night mode

After a minute without touches the screen dims. Touch it once to wake it; that first touch only
wakes the screen and doesn't press anything underneath.

At night (10 PM to 6 AM unless you change it) the screen stays darker. Requests from next door
still wake the screen, but they don't chime unless you turn on Chime at night.

## Settings

Tap the sliders button in the top right corner. Use the tabs along the top to switch pages and
the arrow in the top left to go back. Changes are saved right away and kept after a power cut.

![Settings](screens/settings-alerts.png)

| Tab | Setting | What it does |
|---|---|---|
| Alerts | Request chime | Turns the chime on or off when next door asks. |
| | Repeat every | How often it chimes until you tap On it: 30 s, 45 s, 1 min, 2 min, 5 min, or once. |
| | Volume | Chime loudness, on screens with a speaker. |
| | Test the chime | Plays it once now. |
| Night | Night mode | Dims the screen overnight. |
| | Starts, Ends | Night runs from 8 to 11 PM until 5 to 8 AM. |
| | Chime at night | Off by default: requests at night light the screen silently. |
| Screen | Brightness | Daytime brightness. |
| | Night brightness | Brightness while night mode is on. |
| | Dim after | 30 s, 1 min, 2 min, 5 min, or never. |
| | Wake on request | Lights the screen up when next door asks. |
| Dogs | Auto back in after | How long until the screen marks your dogs as back in if you forget: 10 to 60 minutes. |
| | Shared with next door | Shows that next door can see when your dogs are out. |
| Wi-Fi | Wi-Fi | Your network and its signal strength. |
| | Change network | Pick another Wi-Fi. |
| | Link to next door | Whether the screen is connected to next door. |
| | Forget this Wi-Fi | Removes the saved network and shows the setup screen. The screen stops updating until you set up Wi-Fi again. |

## Setting up Wi-Fi

The first time the screen starts, or after you forget the network, it shows "Let's get
connected". The screen needs a 2.4 GHz network.

![Setup](screens/setup.png)

On the screen itself, tap Choose Wi-Fi, pick your network, type the password and tap Connect.
If your network is hidden, tap "Hidden network? Type its name".

Or use your phone: join the Wi-Fi called WLTDO-Setup. A setup page opens; if it doesn't, go to
192.168.4.1 in your browser. Pick your network and enter its password.

If the password is wrong the screen says "Couldn't connect. Check the password." and you can try
again. If you get stuck, ask next door. Once the screen is online they can help from their side.
