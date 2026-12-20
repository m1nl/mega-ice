# Run in build/firmware after building the unmodified production objects.
include ../../firmware/Makefile

stream.o: ../../test/stream.c
	$(CC) $(CFLAGS) -I. -c $< -o $@

stream.bin: $(OBJS) stream.o
	$(CC) $(LFLAGS) -Wl,--wrap=main,--wrap=sd_init,--wrap=sd_readsector_multi -o stream.elf $^ $(LIBS)
	$(OBJCOPY) -O binary stream.elf $@
