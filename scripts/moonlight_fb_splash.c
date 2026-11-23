#define _GNU_SOURCE
#include <fcntl.h>
#include <linux/fb.h>
#include <linux/kd.h>
#include <math.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

static volatile sig_atomic_t g_stop = 0;
static volatile sig_atomic_t g_finish = 0;
static void on_sig(int s) { (void)s; g_stop = 1; }
static void on_finish(int s) { (void)s; g_finish = 1; }

static double now_sec(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

static int load_ml4k_to_fb(const char *path, uint32_t *fb, uint32_t fbw, uint32_t fbh, uint32_t stride_px) {
    FILE *fp = fopen(path, "rb");
    if (!fp) return -1;
    struct { char magic[4]; uint32_t bx, by, bw, bh; } h;
    if (fread(&h, 1, sizeof(h), fp) != sizeof(h) || memcmp(h.magic, "ML4K", 4) != 0) {
        fclose(fp);
        return -1;
    }
    size_t sz = (size_t)h.bw * h.bh * 4;
    uint32_t *buf = malloc(sz);
    if (!buf) { fclose(fp); return -1; }
    if (fread(buf, 1, sz, fp) != sz) { free(buf); fclose(fp); return -1; }
    fclose(fp);

    if (fbw == 3840 && fbh == 2160) {
        for (uint32_t y = 0; y < h.bh; y++) {
            memcpy(fb + (size_t)(h.by + y) * stride_px + h.bx, buf + (size_t)y * h.bw, h.bw * 4);
        }
    } else {
        uint32_t dst_bx = (uint32_t)((uint64_t)h.bx * fbw / 3840);
        uint32_t dst_by = (uint32_t)((uint64_t)h.by * fbh / 2160);
        uint32_t dst_bw = (uint32_t)((uint64_t)h.bw * fbw / 3840);
        uint32_t dst_bh = (uint32_t)((uint64_t)h.bh * fbh / 2160);
        for (uint32_t y = 0; y < dst_bh; y++) {
            uint32_t sy = (uint32_t)((uint64_t)y * h.bh / dst_bh);
            uint32_t *drow = fb + (size_t)(dst_by + y) * stride_px + dst_bx;
            const uint32_t *srow = buf + (size_t)sy * h.bw;
            for (uint32_t x = 0; x < dst_bw; x++) {
                uint32_t sx = (uint32_t)((uint64_t)x * h.bw / dst_bw);
                drow[x] = srow[sx];
            }
        }
    }
    free(buf);
    return 0;
}

static void draw_bar_range(uint32_t *fb, int x0, int y0, int bar_w, int bar_h,
                           uint32_t stride_px, int from_x, int to_x, uint32_t color) {
    int radius = bar_h / 2;
    if (from_x < 0) from_x = 0;
    if (to_x > bar_w) to_x = bar_w;
    for (int dy = 0; dy < bar_h; dy++) {
        uint32_t *row = fb + (size_t)(y0 + dy) * stride_px;
        int cy = dy - radius;
        for (int dx = from_x; dx < to_x; dx++) {
            int inside = 1;
            if (dx < radius) {
                int cx = radius - dx;
                if (cx * cx + cy * cy > radius * radius) inside = 0;
            } else if (dx >= bar_w - radius) {
                int cx = dx - (bar_w - 1 - radius);
                if (cx * cx + cy * cy > radius * radius) inside = 0;
            }
            if (inside) row[x0 + dx] = color;
        }
    }
}

int main(int argc, char **argv) {
    const char *logo_path = (argc > 1) ? argv[1] : "/usr/local/share/moonlight_logo_4k.bgra";
    double max_sec = (argc > 2) ? atof(argv[2]) : 0.0;

    signal(SIGTERM, on_sig);
    signal(SIGINT, on_sig);
    signal(SIGHUP, SIG_IGN);
    signal(SIGUSR1, on_finish);

    int fd = -1;
    for (int i = 0; i < 60 && !g_stop; i++) {
        fd = open("/dev/fb0", O_RDWR | O_CLOEXEC);
        if (fd >= 0) break;
        usleep(50000);
    }
    if (fd < 0) return 1;

    struct fb_var_screeninfo vinfo;
    struct fb_fix_screeninfo finfo;
    if (ioctl(fd, FBIOGET_VSCREENINFO, &vinfo) < 0 || ioctl(fd, FBIOGET_FSCREENINFO, &finfo) < 0) {
        close(fd);
        return 1;
    }
    if (vinfo.bits_per_pixel != 32) {
        close(fd);
        return 1;
    }

    int tty = open("/dev/tty1", O_RDWR | O_CLOEXEC);
    if (tty >= 0) {
        const char *clr = "\033[?25l\033[2J\033[H";
        if (write(tty, clr, strlen(clr)) < 0) {}
        ioctl(tty, KDSETMODE, KD_GRAPHICS);
    }

    size_t map_size = (size_t)finfo.line_length * vinfo.yres;
    uint32_t *fb = mmap(0, map_size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (fb == MAP_FAILED) {
        if (tty >= 0) { ioctl(tty, KDSETMODE, KD_TEXT); close(tty); }
        close(fd);
        return 1;
    }
    uint32_t stride_px = finfo.line_length / 4;

    memset(fb, 0, map_size);
    load_ml4k_to_fb(logo_path, fb, vinfo.xres, vinfo.yres, stride_px);

    int bar_w = (int)(vinfo.xres * 0.27);
    int bar_h = (int)(vinfo.yres * 0.008);
    if (bar_h < 6) bar_h = 6;
    if (bar_h % 2) bar_h++;
    int x0 = ((int)vinfo.xres - bar_w) / 2;
    int y0 = (int)(vinfo.yres * 0.72);

    draw_bar_range(fb, x0, y0, bar_w, bar_h, stride_px, 0, bar_w, 0xFF2E2E2Eu);

    int prev_fill = 0;
    double t0 = now_sec();
    while (!g_stop && !g_finish) {
        double elapsed = now_sec() - t0;
        if (max_sec > 0.0 && elapsed >= max_sec) break;

        if (tty >= 0) {
            int mode = KD_TEXT;
            if (ioctl(tty, KDGETMODE, &mode) == 0 && mode != KD_GRAPHICS) {
                ioctl(tty, KDSETMODE, KD_GRAPHICS);
                memset(fb, 0, map_size);
                load_ml4k_to_fb(logo_path, fb, vinfo.xres, vinfo.yres, stride_px);
                draw_bar_range(fb, x0, y0, bar_w, bar_h, stride_px, 0, bar_w, 0xFF2E2E2Eu);
                draw_bar_range(fb, x0, y0, bar_w, bar_h, stride_px, 0, prev_fill, 0xFFEBEBEBu);
            }
        }

        double progress = 0.05 + 0.85 * (1.0 - exp(-elapsed / 4.2));
        int fill_w = (int)(bar_w * progress);
        if (fill_w > prev_fill) {
            draw_bar_range(fb, x0, y0, bar_w, bar_h, stride_px, prev_fill, fill_w, 0xFFEBEBEBu);
            prev_fill = fill_w;
        }
        usleep(33000);
    }

    if (g_finish && !g_stop) {
        int start_fill = prev_fill;
        for (int step = 1; step <= 12 && !g_stop; step++) {
            int fill_w = start_fill + (bar_w - start_fill) * step / 12;
            if (fill_w > prev_fill) {
                draw_bar_range(fb, x0, y0, bar_w, bar_h, stride_px, prev_fill, fill_w, 0xFFFFFFFFu);
                prev_fill = fill_w;
            }
            usleep(28000);
        }
        usleep(60000);
    }

    munmap(fb, map_size);
    close(fd);
    if (tty >= 0) {
        ioctl(tty, KDSETMODE, KD_TEXT);
        close(tty);
    }
    return 0;
}
