/*
 * SSDT-KBD-CID.dsl — HONOR BRI-XX (Ryzen 7 8845HS)
 *
 * Problem found on THIS machine (not present on WUJIE14):
 *   The internal PS/2 keyboard is \_SB.PCI0.LPC0.KBC0 with
 *       _HID = FUJ7401   (Fujitsu-style EISA ID, decoded from 0x01749A1A)
 *   and it has NO _CID (verified: no \_SB.PCI0.LPC0.KBC0._CID in the DSDT).
 *   Windows binds it via ACPI\FUJ7401. macOS VoodooPS2Controller matches
 *   PNP0303 / PNP030B / PNP0320, so FUJ7401 alone is not matched and the
 *   built-in keyboard can stay dead.
 *
 * Fix: add a compatible ID instead of byte-patching the DSDT.
 *   Adding _CID is safe here precisely because _CID does not already exist.
 *   This avoids the WUJIE14 approach entirely: their SSDT-HPET-PS2K patches
 *   a device named PS2K, which does not exist on this machine (raw DSDT
 *   contains zero occurrences of "PS2K").
 *
 * If the keyboard still does not attach after this, fall back to a _HID
 * rename patch (FUJ7401 -> PNP0303) rather than adding more SSDTs.
 *
 * Build:  iasl -ve SSDT-KBD-CID.dsl
 * Place:  EFI/OC/ACPI/SSDT-KBD-CID.aml + add to config.plist ACPI/Add
 */
DefinitionBlock ("", "SSDT", 2, "HONOR", "KBDCID", 0x00001000)
{
    External (\_SB.PCI0.LPC0.KBC0, DeviceObj)

    Scope (\_SB.PCI0.LPC0.KBC0)
    {
        Name (_CID, EisaId ("PNP0303"))  // IBM enhanced PS/2 keyboard
    }
}
