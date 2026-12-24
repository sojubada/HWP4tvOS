/* 가상 프린터가 받은 파일을 CUPS 라이브러리로 풀어 우리가 만든 화소와 맞는지 본다. 쓰는 법: decode 파일 → 폭 높이 dpi 합 */
#include <cups/raster.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
int main(int argc, char **argv) {
    int fd = open(argv[1], O_RDONLY);
    cups_raster_t *r = cupsRasterOpen(fd, CUPS_RASTER_READ);
    cups_page_header2_t h;
    unsigned long long sum = 0;
    unsigned w = 0, t = 0, dpi = 0, pages = 0;
    while (r && cupsRasterReadHeader2(r, &h)) {
        unsigned char *line = malloc(h.cupsBytesPerLine);
        for (unsigned y = 0; y < h.cupsHeight; y++) {
            if (!cupsRasterReadPixels(r, line, h.cupsBytesPerLine)) { printf("short page=%u y=%u\n", pages + 1, y); return 1; }
            for (unsigned i = 0; i < h.cupsBytesPerLine; i++) sum = (sum * 31 + line[i]) & 0xFFFFFFFFULL;
        }
        free(line);
        fprintf(stderr, "page %u %ux%u bpp=%u cs=%d duplex=%d tumble=%d size=%s total=%u\n", ++pages, h.cupsWidth, h.cupsHeight, h.cupsBitsPerPixel, h.cupsColorSpace, h.Duplex, h.Tumble, h.cupsPageSizeName, h.cupsInteger[0]);
        w = h.cupsWidth; t = h.cupsHeight; dpi = h.HWResolution[0];
    }
    printf("%u %u %u %llu\n", w, t, dpi, sum);
    return pages == 2 ? 0 : 1;
}
