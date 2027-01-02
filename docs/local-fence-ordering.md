# Local FENCE retirement barrier

Base MISC-MEM funct3=000 has its own decode and rename bit. Register-looking fields are ignored, no architectural destination is allocated, and the reservation station cannot issue it in lane 1. The decoder isolates it in either fetch slot, like a machine CSR operation. The dispatch gate requires an empty older ROB and no committed-store publication pending; a shared serialization latch prevents younger allocations until the isolated operation retires. Redirect/reset clears the latch. CSR bank access and system trap decoding still require the distinct CSR bit.

The physical acceptance program runs through actual boot ROM, instruction cache, AXI crossbar and BRAM. It observes two fences: an older cold load before an independent cold load, then a committed store before a reload of the modified word. It checks retirement values, isolated allocation/empty ROB/store publication and later actual memory issue. The literal decoder oracle verifies ignored source/destination fields and rejects FENCE.I and other reserved funct3 encodings.

This is a conservative single-core local memory-ordering boundary. It does not flush dirty cache lines to external observers, establish coherence or full RVWMO, or implement FENCE.I. All predecessor/successor combinations use the same stronger local drain rule.
