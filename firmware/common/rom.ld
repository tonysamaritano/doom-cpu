ENTRY(_start)
SECTIONS
{
    .text 0 : { *(.text.start) *(.text .text.*) }
}
ASSERT(_start == 0, "reset entry must be at address zero")
