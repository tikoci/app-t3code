# T3 Code in a VM

The app-t3code image in a small Debian VM for UTM on a Mac. This is a preview: nothing is released, and the bundles are artifacts of the `vm` workflow. Proxmox is next ([#101](https://github.com/tikoci/app-t3code/issues/101)).

Open the `.utm` bundle and start it. The VM's window is a root console that says where T3 is. What is open to whom is in [SECURITY.md](../SECURITY.md).

## Console commands

| Command | What it does |
|---|---|
| `pair` | Prints a new sign-in link for a browser or the T3 Code desktop app |
| `lan on`, `lan off` | Lets other computers on your network open T3, or not (the default) |
| `t3app status` | Shows tools, agents and skills |
| `data-disk` | Lists disks, and prepares a blank one for T3's data |

## Use it from the T3 Code desktop app

Run `pair` in the console and click **Open in T3 Code on this computer**. If nothing opens, go to **Settings → Environments → Add environment → Remote link** in the app and paste the address that `pair` prints.

Paste the whole address. A bare `t3code.local` becomes `https://t3code.local`, and the VM serves plain HTTP on port 3773. The app then shows the VM beside your Mac, and each thread runs on the one you pick.

Running two of these VMs? Both may answer to `t3code.local`. Use the address from the **Browser** line instead.

## Who can reach whom

Measured with UTM 5.0.9 on macOS 26 and an Intel Mac, on UTM's **Shared** network. The VM opens every port there, for labs and dev servers.

| From, to | Apple bundle | QEMU bundle |
|---|---|---|
| Mac to VM | yes | yes |
| VM to a service on the Mac, at the adapter's gateway address | yes | yes |
| VM to another VM on the same UTM backend | **no**, macOS keeps them apart | yes |
| VM to a VM on the other backend | no, a different network | no |

So use the QEMU bundle when VMs have to talk to each other. A service on the Mac has to listen on more than `127.0.0.1`. On the **Bridged** adapter the VM can connect out to anything on your network, but only T3 can be opened from there, after `lan on`.

## Let agents on the Mac use the VM

Adding the VM to the app lets you use both. To let agents on the Mac start and follow threads in the VM, link the two as well, in **Settings → Environments → Linked environments → Link**. The Mac is the source and the VM the target. If it asks for a pairing code, `pair` prints one.

One direction is enough for most work, and it opens nothing on the Mac. For **Also link … back**, the VM has to reach T3 on the Mac, which needs **Network access** in the Mac app. That opens T3 on the Mac to your whole network, not only to the VM.

T3's own guide is [Remote access](https://github.com/pingdotgg/t3code/blob/main/docs/user/remote-access.md).
