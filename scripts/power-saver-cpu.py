import asyncio
import json
import re
import sys
from pathlib import Path

CPU_ROOT = Path("/sys/devices/system/cpu")
TURBO = CPU_ROOT / "intel_pstate/no_turbo"
SAVED = Path("/run/power-saver-cpu/previous.json")
PCIE_ASPM = Path("/sys/module/pcie_aspm/parameters/policy")
IGPU_DRM_ROOT = Path("/sys/bus/pci/devices/0000:00:02.0/drm")
IGPU_BOOST_MAX_MHZ = 600
UPOWER = "org.freedesktop.UPower"
PPD = "org.freedesktop.UPower.PowerProfiles"
SERVICES = {UPOWER: "/org/freedesktop/UPower", PPD: "/org/freedesktop/UPower/PowerProfiles"}


def read(path):
    return path.read_text().strip()


def write(path, value):
    path.write_text(f"{value}\n")


def selected_choice(path):
    value = read(path)
    match = re.search(r"\[([^]]+)]", value)
    return match.group(1) if match else value


def find_igpu_gt(drm_root=IGPU_DRM_ROOT):
    if not drm_root.is_dir():
        return None
    for candidate in sorted(drm_root.glob("card*/gt/gt0")):
        if candidate.is_dir():
            return candidate
    return None


def write_optional(path, value, label):
    try:
        write(path, value)
    except OSError as error:
        print(f"{label} left unchanged: {error}", flush=True)


def match_rules():
    rules = []
    for name, path in SERVICES.items():
        rules.append(
            "type='signal',interface='org.freedesktop.DBus.Properties',"
            f"member='PropertiesChanged',path='{path}'"
        )
        rules.append(
            "type='signal',interface='org.freedesktop.DBus',"
            f"member='NameOwnerChanged',arg0='{name}'"
        )
    return rules


def restore(turbo=TURBO, saved=SAVED, pcie_aspm=PCIE_ASPM, igpu_gt=None):
    if not saved.exists():
        return

    previous = json.loads(saved.read_text())
    if previous["turbo"] not in ("0", "1"):
        raise ValueError("Invalid saved turbo state")

    write(turbo, previous["turbo"])
    if previous.get("pcie_aspm") is not None and pcie_aspm.exists():
        write_optional(pcie_aspm, previous["pcie_aspm"], "PCIe ASPM policy")
    gt = igpu_gt if igpu_gt is not None else find_igpu_gt()
    if gt is not None:
        slpc = gt / "slpc_power_profile"
        if previous.get("igpu_slpc") is not None and slpc.exists():
            write_optional(slpc, previous["igpu_slpc"], "iGPU SLPC profile")
        boost = gt / "rps_boost_freq_mhz"
        if previous.get("igpu_boost_mhz") is not None and boost.exists():
            write_optional(boost, previous["igpu_boost_mhz"], "iGPU boost frequency")
    saved.unlink()
    print("Restored the previous turbo, PCIe, and iGPU policy", flush=True)


def apply(
    on_battery,
    profile,
    turbo=TURBO,
    saved=SAVED,
    pcie_aspm=PCIE_ASPM,
    igpu_gt=None,
):
    if not (on_battery and profile == "power-saver"):
        restore(turbo, saved, pcie_aspm, igpu_gt)
        return

    gt = igpu_gt if igpu_gt is not None else find_igpu_gt()
    slpc = (gt / "slpc_power_profile") if gt is not None else None
    boost = (gt / "rps_boost_freq_mhz") if gt is not None else None

    if not saved.exists():
        previous = {
            "turbo": read(turbo),
            "pcie_aspm": selected_choice(pcie_aspm) if pcie_aspm.exists() else None,
            "igpu_slpc": selected_choice(slpc) if (slpc is not None and slpc.exists()) else None,
            "igpu_boost_mhz": int(read(boost)) if (boost is not None and boost.exists()) else None,
        }
        if previous["turbo"] not in ("0", "1"):
            raise ValueError("Invalid current turbo state")
        temporary = saved.with_suffix(".tmp")
        temporary.write_text(json.dumps(previous, sort_keys=True) + "\n")
        temporary.replace(saved)
    else:
        previous = json.loads(saved.read_text())

    try:
        write(turbo, 1)
        if pcie_aspm.exists():
            write_optional(pcie_aspm, "powersupersave", "PCIe ASPM policy")
        if slpc is not None and slpc.exists():
            write_optional(slpc, "power_saving", "iGPU SLPC profile")
        if boost is not None and boost.exists():
            current_boost = previous.get("igpu_boost_mhz")
            if current_boost is None:
                current_boost = int(read(boost))
            write_optional(
                boost,
                min(IGPU_BOOST_MAX_MHZ, current_boost),
                "iGPU boost frequency",
            )
        print("Disabled turbo and enabled PCIe and iGPU power saving", flush=True)
    except BaseException:
        restore(turbo, saved, pcie_aspm, igpu_gt)
        raise


def profile_on_power_change(was_on_battery, on_battery, profile):
    if was_on_battery is False and on_battery and profile == "performance":
        return "balanced"
    return None


async def main():
    from dbus_next import BusType, Message, MessageType, Variant
    from dbus_next.aio import MessageBus

    bus = await MessageBus(bus_type=BusType.SYSTEM).connect()
    changed = asyncio.Event()

    async def call(message):
        reply = await bus.call(message)
        if reply.message_type == MessageType.ERROR:
            raise RuntimeError(f"D-Bus error: {reply.error_name}")
        return reply

    def event(message):
        if message.message_type != MessageType.SIGNAL:
            return
        if message.interface == "org.freedesktop.DBus.Properties" and message.path in SERVICES.values():
            if {"OnBattery", "ActiveProfile"}.intersection(message.body[1]) or {
                "OnBattery", "ActiveProfile"
            }.intersection(message.body[2]):
                changed.set()
        elif (
            message.interface == "org.freedesktop.DBus"
            and message.member == "NameOwnerChanged"
            and message.body[0] in SERVICES
        ):
            changed.set()

    bus.add_message_handler(event)
    for rule in match_rules():
        await call(
            Message(
                destination="org.freedesktop.DBus",
                path="/org/freedesktop/DBus",
                interface="org.freedesktop.DBus",
                member="AddMatch",
                signature="s",
                body=[rule],
            )
        )

    async def get(service, prop):
        reply = await call(
            Message(
                destination=service,
                path=SERVICES[service],
                interface="org.freedesktop.DBus.Properties",
                member="Get",
                signature="ss",
                body=[service, prop],
            )
        )
        return reply.body[0].value

    async def set_profile(profile):
        await call(
            Message(
                destination=PPD,
                path=SERVICES[PPD],
                interface="org.freedesktop.DBus.Properties",
                member="Set",
                signature="ssv",
                body=[PPD, "ActiveProfile", Variant("s", profile)],
            )
        )

    async def reconcile():
        was_on_battery = None
        changed.set()
        while True:
            await changed.wait()
            changed.clear()
            on_battery = await get(UPOWER, "OnBattery")
            profile = await get(PPD, "ActiveProfile")
            next_profile = profile_on_power_change(was_on_battery, on_battery, profile)
            was_on_battery = on_battery
            if next_profile is not None:
                await set_profile(next_profile)
                profile = next_profile
                print(f"Switched profile to {profile} on battery", flush=True)
            apply(on_battery, profile)

    tasks = [asyncio.create_task(reconcile()), asyncio.create_task(bus.wait_for_disconnect())]
    done, pending = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
    for task in pending:
        task.cancel()
    for task in done:
        task.result()
    raise ConnectionError("System bus disconnected")


if __name__ == "__main__":
    if sys.argv[1:] == ["--restore"]:
        restore()
    elif not sys.argv[1:]:
        asyncio.run(main())
    else:
        raise SystemExit("usage: power-saver-cpu.py [--restore]")
