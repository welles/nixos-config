// A full battery and a connected power adapter for the guest. NVIDIA's
// Windows driver refuses to start laptop GPUs (code 43) without a battery.
DefinitionBlock ("", "SSDT", 1, "NIXOS", "BATTERY", 0x00000001)
{
    External (\_SB.PCI0, DeviceObj)

    Scope (\_SB.PCI0)
    {
        Device (AC0)
        {
            Name (_HID, "ACPI0003")
            Name (_PCL, Package () { \_SB })
            Method (_STA, 0, NotSerialized) { Return (0x0F) }
            Method (_PSR, 0, NotSerialized) { Return (One) }
        }

        Device (BAT0)
        {
            Name (_HID, EisaId ("PNP0C0A"))
            Name (_UID, Zero)
            Name (_PCL, Package () { \_SB })
            Method (_STA, 0, NotSerialized) { Return (0x1F) }
            Name (_BIF, Package ()
            {
                One,     // unit: mAh
                0x1770,  // design capacity
                0x1770,  // last full capacity
                One,     // rechargeable
                0x39D0,  // design voltage (mV)
                0x0258,  // warning capacity
                0x012C,  // low capacity
                0x3C,    // granularity low to warning
                0x3C,    // granularity warning to full
                "BAT0",
                "1",
                "LION",
                "NIXOS"
            })
            Name (_BST, Package ()
            {
                Zero,    // neither charging nor discharging
                Zero,    // current
                0x1770,  // remaining capacity
                0x39D0   // voltage (mV)
            })
        }
    }
}
