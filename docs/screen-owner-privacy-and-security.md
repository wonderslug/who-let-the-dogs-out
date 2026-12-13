# Your WLTDO screen: what it shares and how to keep it safe

This page is for the person who has the Who Let The Dogs Out screen at home. It explains what
the screen sends to us, what it never sends, what your own network can see, and a few things
you can do to keep it safe. In this page, "we" means the household that runs the Home Assistant
system next door, and "you" means the household with the screen.

It describes the screen's software as of December 2026, on the Waveshare ESP32-S3-Touch-LCD-4B
screen.

## The short version

The screen keeps your side on the screen itself: whether your dogs are out, the auto back in
countdown, the requests between us, and how long each lasts. It shares that with us, along
with the name we gave your household and whether it is online. It shows you our dogs' status,
but it gets no camera images, only "Inside", "Possibly Outside" or "Outside". The screen has no
camera. Its board has microphones, but the software never turns them on; the speaker only plays
the chime. It keeps your Wi-Fi password to itself, and it can't be used to reach your computers
or phones. We can update its software from our side, so you are trusting us with what
it runs.

If other neighbors also have a screen, they don't see yours and you don't see theirs. Only our
Home Assistant sees every screen.

```mermaid
flowchart LR
    subgraph You["Your house"]
        S["WLTDO screen"]
        W["Your Wi-Fi router"]
        D["Your other devices<br/>(phones, laptops, TV)"]
    end
    subgraph Us["Our house"]
        HA["Our Home Assistant"]
    end
    S -- "your dogs' status, requests, timings,<br/>online/offline, device details" --> HA
    HA -- "our dogs' status,<br/>two requests, timing changes" --> S
    S --- W
    W --- D
    S -. "no traffic to or from<br/>your other devices" .- D
```

## What the screen sends to us

All of this travels through an encrypted link (WireGuard) between the screen and our router.
Your Wi-Fi only carries it; it can't read it.

| What | When | What we can learn from it |
|---|---|---|
| Your dogs: Inside, Possibly Outside or Outside, and when the auto back in ends | When it changes | When you let your dogs out and bring them in. Home Assistant keeps a history of these with times. |
| Requests: when you ask us to bring ours in, and whether you answered ours | When it changes | When you ask, and when you tap On it |
| The four timings: auto back in, how long "possibly out" lasts, and how long each request stays open | When they change | How long you usually leave your dogs out |
| Your household's name on the screen (for example "Sam & Alex") | When our system connects | Which screen is yours; it appears in our notifications and on our Dogs page |
| Whether the screen is connected | All the time | If the screen drops off, we see it. That can mean your power or internet is out, or the screen was unplugged. |
| Device details | When our system connects | The model, software version and the screen's hardware address |
| Your internet address | When the secure link connects | Our router sees the public address your internet provider gave you, which can roughly show your provider and area |

At our house, your dogs' status shows on our Home Assistant Dogs page and on a small screen on
our wall. Your requests show on the Dogs page and our phones, and a new request also pops up on
our living room TV with your household's name. Anyone in our house can see those.

The screen also writes a technical log. Nothing stores it: we only see it while one of us has a
log window open, usually when we are fixing something. While it is open, the log shows your
Wi-Fi network's name, the screen's address on your network, your router's address and the
signal strength. It does not record where the screen was touched, or anything typed on the
on-screen keyboard, so your Wi-Fi password never appears in it.

## What we can do to the screen

Our Home Assistant can do exactly three things to your screen, besides software updates:

- Ask you to bring your dogs in. The screen accepts this only while it says your dogs are out
  or possibly out, and only one request at a time.
- Tell it we're on it, after you asked us.
- Change the four timings above. You can change the auto back in time back in Settings › Dogs.

We can't mark your dogs as in or out, press your buttons, or answer a request for you.

## What the screen does not do

- It has no camera, and it doesn't listen. The board has microphones and a motion sensor,
  but the software never switches them on. Its audio chip is used only to play the chime, and
  we can't play sounds on it from our side.
- It does not send us your Wi-Fi password. The password is stored on the screen only.
- It does not send us the list of nearby Wi-Fi networks it sees when you choose a network.
- It does not send us your chime, volume, night mode, brightness or dimming settings, or when
  the screen wakes and dims. Those stay on the screen.
- We can't control the screen's brightness or turn it off from our side. Only the screen and
  your settings on it do that.
- It does not connect our network to yours. The secure link only carries traffic between the
  screen and two machines at our house: our Home Assistant and the computer we use to update
  it. The screen does not pass traffic on, so nothing at our house can reach your phones,
  computers or other devices through it.
- It does not use any cloud service or account. Apart from the secure link, it only looks up
  our router's address (DNS) and gets the time from the public pool.ntp.org time servers.

## What your own network can see

Your router and the devices on your Wi-Fi can see that the screen exists. It does not announce
itself on your network: our system reaches it only through the secure link. It has two
service ports open on your network, one for our Home Assistant and one for software updates.
Both are locked with keys only we have. Its traffic to us is encrypted, so your network sees
only that it is talking to our router, not what it says.

## Updates and trust

We can update the screen's software through the secure link. An update can change anything on
this page, including what the screen sends. Ask us what changed in an update; it is a fair
question.

## Things you can do

### Put it on a guest or smart-home network

If your router has a guest network or a separate network for smart devices, put the screen
there. That keeps it apart from your computers and phones even if something goes wrong with
it. It needs to reach the internet; it doesn't need anything else on your network.

### Use strong Wi-Fi security

Use WPA2 or WPA3 with a good password. If your router offers "Protected Management Frames"
(sometimes "PMF" or "802.11w"), turn it on. It makes it much harder for someone nearby to knock
the screen off your Wi-Fi, which matters because of the setup hotspot below.

### Watch for the setup hotspot

The screen can create its own open Wi-Fi network called `WLTDO-Setup`. It does this when no
Wi-Fi network is saved, and also when it hasn't been able to reach your Wi-Fi for a minute.
While that network is up, anyone in range can join it without a password and use it to change
the screen's Wi-Fi or install different software on it. That software would be on your home
network and would know your Wi-Fi password.

- Set up Wi-Fi on the screen itself ("Set up Wi-Fi on this screen") instead of with a phone, so
  the hotspot is up for as short a time as possible.
- If you see `WLTDO-Setup` in your phone's Wi-Fi list when you didn't expect it, unplug the
  screen and tell us.
- Our security review recommends removing the open hotspot. This advice applies until that's
  done.

### Think about who can touch it

Anyone who can touch the screen can open Settings › Wi-Fi › Forget, which disconnects it and
starts the open hotspot straight away. Mount it inside, where people walking past outside
can't reach it.

### If you change your Wi-Fi password

The screen will show "No connection". After a minute it also starts the setup hotspot. Open
Settings › Wi-Fi › Choose on the screen and enter the new password there.

### If you give it back, or it's lost or stolen

The screen stores your Wi-Fi password and the key for the secure link to our house.

- Before handing it back or passing it on, use Settings › Wi-Fi › Forget.
- If it's lost or stolen, tell us so we can disable its key on our router. Changing your Wi-Fi
  password is a good idea too, since someone with the screen and a USB cable can read what it
  stores.

### Unplugging is always fine

You can unplug the screen at any time. Nothing breaks at your house or ours; we just see it go
offline, and it reconnects when you plug it back in.

## The hidden technical page

Holding a finger on the clock opens a technical page. It shows connection details, including
our router's internet name and address. Nothing on it changes how the screen behaves. Visitors
who find it would learn our address, so there's no need to show it to anyone.
