/*
 * SSDT-USBX.dsl — HONOR BRI-XX (Ryzen 7 8845HS)
 *
 * Why this table is needed:
 *   This machine's DSDT defines NO USBX object (verified by AML namespace
 *   walk: \_SB.USBX absent). Without it macOS applies conservative USB
 *   current limits and iPhone/iPad charging plus bus-powered docks misbehave.
 *
 * Why the repo's SSDT-EC-USBX.aml must NOT be used:
 *   That table opens Scope(\_SB.PCI0.SBRG) and creates SBRG.EC. This machine
 *   has no SBRG at all (DSDT uses \_SB.PCI0.LPC0), and it already has a real
 *   EC at \_SB.PCI0.LPC0.EC0 (_HID PNP0C09, _CRS = IO 0x62/0x66). Loading the
 *   WUJIE14 table would reference a non-existent scope.
 *   Only the \_SB.USBX half is portable, and it is reproduced here with the
 *   exact same current values decoded from the repo's AML:
 *     kUSBSleepPowerSupply       = 0x13EC (5100 mA)
 *     kUSBSleepPortCurrentLimit  = 0x0834 (2100 mA)
 *     kUSBWakePowerSupply        = 0x13EC (5100 mA)
 *     kUSBWakePortCurrentLimit   = 0x0834 (2100 mA)
 *
 * Build:  iasl -ve SSDT-USBX.dsl   (or drop into MaciASL and Save As AML)
 * Place:  EFI/OC/ACPI/SSDT-USBX.aml  + add to config.plist ACPI/Add
 */
DefinitionBlock ("", "SSDT", 2, "HONOR", "USBX", 0x00001000)
{
    Scope (\_SB)
    {
        Device (USBX)
        {
            Name (_ADR, Zero)  // 0x00000000

            Method (_STA, 0, NotSerialized)
            {
                Return (0x0F)   // present, enabled, decoding, functional
            }

            Method (_DSM, 4, NotSerialized)
            {
                If (LEqual (Arg2, Zero))
                {
                    Return (Buffer (One) { 0x03 })
                }

                Return (Package (0x08)
                {
                    "kUSBSleepPowerSupply",       0x13EC,
                    "kUSBSleepPortCurrentLimit",  0x0834,
                    "kUSBWakePowerSupply",        0x13EC,
                    "kUSBWakePortCurrentLimit",   0x0834
                })
            }
        }
    }
}
