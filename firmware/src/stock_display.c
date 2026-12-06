#include <stdint.h>

enum { WIDTH = 600, HEIGHT = 800, OPEN_READ_WRITE = 2, MAP_SHARED = 1 };
enum { ARM_EXIT = 1, ARM_READ = 3, ARM_WRITE = 4, ARM_OPEN = 5, ARM_IOCTL = 54, ARM_MMAP2 = 192 };
enum { FBIOGET_VSCREENINFO = 0x4600, FBIOGET_FSCREENINFO = 0x4602 };

/* Linux framebuffer user API as laid out on 32-bit ARM. */
struct color_field {
    uint32_t offset, length, msb_right;
};

struct fb_var_screeninfo {
    uint32_t xres, yres, xres_virtual, yres_virtual, xoffset, yoffset;
    uint32_t bits_per_pixel, grayscale;
    struct color_field red, green, blue, transparency;
    uint32_t nonstd, activate, height, width, accel_flags;
    uint32_t pixclock, left_margin, right_margin, upper_margin, lower_margin;
    uint32_t hsync_len, vsync_len, sync, vmode, rotate, reserved[5];
};

struct fb_fix_screeninfo {
    char id[16];
    uint32_t smem_start, smem_len, type, type_aux, visual;
    uint16_t xpanstep, ypanstep, ywrapstep;
    uint32_t line_length, mmio_start, mmio_len, accel;
    uint16_t reserved[3];
};

struct rectangle {
    uint32_t top, left, width, height;
};

/* Kindle Touch 2.6.31 EPDC ioctl layout, including the Lab126 fields. */
struct epdc_update {
    struct rectangle region;
    uint32_t waveform, mode, marker, histogram_bw, histogram_gray;
    int32_t temperature;
    uint32_t flags;
    uint32_t alternate_address, alternate_width, alternate_height;
    struct rectangle alternate_region;
};

#define EPDC_SEND 0x4048462e
#define EPDC_WAIT 0x4004462f
_Static_assert(sizeof(struct epdc_update) == 72, "Kindle Touch EPDC update ioctl");
_Static_assert(sizeof(struct fb_var_screeninfo) == 160, "ARM variable framebuffer API");
_Static_assert(sizeof(struct fb_fix_screeninfo) == 68, "ARM fixed framebuffer API");

static struct fb_var_screeninfo variable;
static struct fb_fix_screeninfo fixed;
static unsigned char pixels[WIDTH * HEIGHT];
static struct epdc_update update = {
    .waveform = 2, /* GC16 */
    .mode = 1, /* Full refresh */
    .marker = 1,
    .temperature = 0x1000, /* Ambient temperature */
};

/* Call the ARM EABI directly so the renderer works with the 2.6 stock kernel. */
static long syscall(long number, long a, long b, long c, long d, long e, long f)
{
    register long r0 asm("r0") = a;
    register long r1 asm("r1") = b;
    register long r2 asm("r2") = c;
    register long r3 asm("r3") = d;
    register long r4 asm("r4") = e;
    register long r5 asm("r5") = f;
    register long r7 asm("r7") = number;
    asm volatile("svc 0" : "+r"(r0) : "r"(r1), "r"(r2), "r"(r3), "r"(r4), "r"(r5), "r"(r7) : "memory", "cc");
    return r0;
}

static void say(const char *message)
{
    unsigned length = 0;
    while (message[length])
        ++length;
    syscall(ARM_WRITE, 1, (long)message, length, 0, 0, 0);
}

static void number(unsigned value)
{
    char digits[11];
    unsigned start = sizeof(digits);
    digits[--start] = '\0';
    do {
        digits[--start] = '0' + value % 10;
        value /= 10;
    } while (value);
    say(digits + start);
}

static int error(const char *step, long code)
{
    say(step);
    say(" failed with errno ");
    number((unsigned)-code);
    say("\n");
    return 1;
}

static long ioctl(long fd, unsigned command, void *argument)
{
    return syscall(ARM_IOCTL, fd, command, (long)argument, 0, 0, 0);
}

static int render(void)
{
    long image = syscall(ARM_OPEN, (long)"/probe/sample.gray", 0, 0, 0, 0, 0);
    if (image < 0)
        return error("Open sample image", image);
    unsigned read_bytes = 0;
    while (read_bytes < sizeof(pixels)) {
        long count = syscall(ARM_READ, image, (long)(pixels + read_bytes), sizeof(pixels) - read_bytes, 0, 0, 0);
        if (count < 0)
            return error("Read sample image", count);
        if (count == 0) {
            say("Sample image ended before all pixels were read\n");
            return 1;
        }
        read_bytes += count;
    }

    long fb = syscall(ARM_OPEN, (long)"/dev/fb0", OPEN_READ_WRITE, 0, 0, 0, 0);
    if (fb < 0)
        return error("Open framebuffer", fb);
    long result = ioctl(fb, FBIOGET_VSCREENINFO, &variable);
    if (result < 0)
        return error("Read framebuffer geometry", result);
    result = ioctl(fb, FBIOGET_FSCREENINFO, &fixed);
    if (result < 0)
        return error("Read framebuffer layout", result);

    say("Framebuffer geometry ");
    number(variable.xres);
    say(" x ");
    number(variable.yres);
    say(" at ");
    number(variable.bits_per_pixel);
    say(" bpp, line length ");
    number(fixed.line_length);
    say(" bytes\n");

    const unsigned bytes_per_pixel = variable.bits_per_pixel / 8;
    const int landscape = variable.xres == HEIGHT && variable.yres == WIDTH;
    const int portrait = variable.xres == WIDTH && variable.yres == HEIGHT;
    const int supported_depth = variable.bits_per_pixel == 8 ||
        (variable.bits_per_pixel == 16 && variable.red.length == 5 &&
         variable.green.length == 6 && variable.blue.length == 5 &&
         variable.green.offset == 5);
    const uint64_t row_end = ((uint64_t)variable.xoffset + variable.xres) * bytes_per_pixel;
    const uint64_t last_row = (uint64_t)variable.yoffset + variable.yres - 1;
    if ((!portrait && !landscape) || !supported_depth || row_end > fixed.line_length ||
        last_row * fixed.line_length + row_end > fixed.smem_len) {
        say("Unsupported framebuffer layout\n");
        return 1;
    }

    long mapping = syscall(ARM_MMAP2, 0, fixed.smem_len, 3, MAP_SHARED, fb, 0);
    if ((unsigned long)mapping >= (unsigned long)-4095)
        return error("Map framebuffer", mapping);
    for (unsigned y = 0; y < variable.yres; ++y) {
        unsigned char *row = (unsigned char *)mapping +
            (y + variable.yoffset) * fixed.line_length + variable.xoffset * bytes_per_pixel;
        for (unsigned x = 0; x < variable.xres; ++x) {
            unsigned grey = landscape ? pixels[(HEIGHT - 1 - x) * WIDTH + y] : pixels[y * WIDTH + x];
            if (bytes_per_pixel == 1) {
                row[x] = variable.grayscale == 2 ? 255 - grey : grey;
            } else {
                ((uint16_t *)row)[x] = ((grey >> 3) << 11) | ((grey >> 2) << 5) | (grey >> 3);
            }
        }
    }

    update.region.width = variable.xres;
    update.region.height = variable.yres;
    result = ioctl(fb, EPDC_SEND, &update);
    if (result < 0)
        return error("Submit e-ink refresh", result);
    say("Full e-ink refresh submitted\n");
    result = ioctl(fb, EPDC_WAIT, &update.marker);
    if (result < 0)
        return error("Wait for e-ink refresh", result);
    say("Full e-ink refresh completed\n");
    return 0;
}

__attribute__((noreturn)) void _start(void)
{
    syscall(ARM_EXIT, render(), 0, 0, 0, 0, 0);
    __builtin_unreachable();
}
