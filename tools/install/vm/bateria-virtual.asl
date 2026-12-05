/*
 * bateria-virtual.asl — Batería ACPI para la VM de Windows (Project Genesis).
 *
 * El controlador de NVIDIA para GPU de portátil no arranca (código 43) si el
 * equipo no tiene batería. Con la RTX por VFIO, la VM necesita una: este SSDT
 * añade un dispositivo de batería (PNP0C0A) bajo \_SB.PCI0 con valores fijos
 * (enchufado, carga completa). genesis-windows lo pasa con -acpitable solo en
 * modo rtx. Se compila con iasl (acpica-tools) en arranque-directo.sh.
 */
DefinitionBlock ("", "SSDT", 1, "GENESS", "BATERIA", 0x00000001)
{
    External (_SB_.PCI0, DeviceObj)

    Scope (_SB.PCI0)
    {
        Device (BAT0)
        {
            Name (_HID, EisaId ("PNP0C0A"))
            Name (_UID, Zero)

            Method (_STA, 0, NotSerialized)
            {
                Return (0x1F)
            }

            /* Información estática: mWh, capacidad de diseño y real 73 Wh, 15,4 V. */
            Method (_BIF, 0, NotSerialized)
            {
                Return (Package (0x0D)
                {
                    Zero,           /* unidades: mWh */
                    0x00011D28,     /* capacidad de diseño: 73000 mWh */
                    0x00011D28,     /* última carga completa */
                    One,            /* recargable */
                    0x00003C28,     /* voltaje de diseño: 15400 mV */
                    0x00000BB8,     /* aviso: 3000 mWh */
                    0x000005DC,     /* bajo: 1500 mWh */
                    One,
                    One,
                    "Genesis",
                    "0001",
                    "LION",
                    "Project Genesis"
                })
            }

            /* Estado: ni cargando ni descargando, llena. */
            Method (_BST, 0, NotSerialized)
            {
                Return (Package (0x04)
                {
                    Zero,           /* estado */
                    Zero,           /* consumo actual */
                    0x00011D28,     /* capacidad restante */
                    0x00003C28      /* voltaje actual */
                })
            }
        }

        /* Adaptador de corriente conectado. */
        Device (AC0)
        {
            Name (_HID, "ACPI0003")
            Name (_UID, Zero)
            Name (_PCL, Package (0x01) { \_SB })

            Method (_PSR, 0, NotSerialized)
            {
                Return (One)
            }

            Method (_STA, 0, NotSerialized)
            {
                Return (0x0F)
            }
        }
    }
}
