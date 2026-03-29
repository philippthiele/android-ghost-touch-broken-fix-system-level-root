/*
 * touch_filter - System-level touch event filter for Android devices
 *
 * Exclusively grabs a touchscreen input device, filters out touch contacts
 * in a specified coordinate range (broken row/column), and forwards all
 * other events through a virtual input device created via uinput.
 *
 * Designed for MT Protocol A (SYN_MT_REPORT-based) touchscreens.
 *
 * Usage: touch_filter <event_device> <coord_min> <coord_max> [options]
 *   --axis=x|y    Which axis to filter (default: x)
 *   --margin=N    Extra pixels of margin on each side (default: 0)
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <signal.h>
#include <linux/input.h>
#include <linux/uinput.h>
#include <sys/ioctl.h>

#define MAX_CONTACT_EVENTS 64
#define FILTER_AXIS_X 0
#define FILTER_AXIS_Y 1

static volatile int running = 1;

static void signal_handler(int sig)
{
    (void)sig;
    running = 0;
}

static int open_input_device(const char *path)
{
    int fd;
    char name[256] = "Unknown";

    fd = open(path, O_RDONLY);
    if (fd < 0) {
        fprintf(stderr, "Error: cannot open %s: %s\n", path, strerror(errno));
        return -1;
    }

    ioctl(fd, EVIOCGNAME(sizeof(name)), name);
    printf("Opened input device: %s (%s)\n", path, name);

    if (ioctl(fd, EVIOCGRAB, 1) < 0) {
        fprintf(stderr, "Error: EVIOCGRAB failed: %s\n", strerror(errno));
        fprintf(stderr, "Root access is required to grab the input device.\n");
        close(fd);
        return -1;
    }

    printf("Exclusively grabbed %s\n", path);
    return fd;
}

static void set_evbits(int uinput_fd, int real_fd, unsigned int type,
                       unsigned long req, int max_code)
{
    unsigned long bits[(max_code + 8 * sizeof(unsigned long) - 1) /
                       (8 * sizeof(unsigned long))];
    int i;

    memset(bits, 0, sizeof(bits));
    if (ioctl(real_fd, EVIOCGBIT(type, sizeof(bits)), bits) < 0)
        return;

    for (i = 0; i < max_code; i++) {
        if (bits[i / (8 * sizeof(unsigned long))] &
            (1UL << (i % (8 * sizeof(unsigned long))))) {
            ioctl(uinput_fd, req, i);
        }
    }
}

static int create_virtual_device(int real_fd)
{
    int fd;
    unsigned long evbits[(EV_MAX + 8 * sizeof(unsigned long) - 1) /
                         (8 * sizeof(unsigned long))];
    struct input_id real_id;
    char real_name[256] = "Unknown";
    int i;

    fd = open("/dev/uinput", O_WRONLY | O_NONBLOCK);
    if (fd < 0) {
        /* Try alternative path */
        fd = open("/dev/input/uinput", O_WRONLY | O_NONBLOCK);
    }
    if (fd < 0) {
        fprintf(stderr, "Error: cannot open /dev/uinput: %s\n", strerror(errno));
        return -1;
    }

    /* Query which event types the real device supports */
    memset(evbits, 0, sizeof(evbits));
    if (ioctl(real_fd, EVIOCGBIT(0, sizeof(evbits)), evbits) < 0) {
        fprintf(stderr, "Error: EVIOCGBIT failed: %s\n", strerror(errno));
        close(fd);
        return -1;
    }

    /* Enable each supported event type and its codes on the virtual device */
    for (i = 0; i < EV_MAX; i++) {
        if (!(evbits[i / (8 * sizeof(unsigned long))] &
              (1UL << (i % (8 * sizeof(unsigned long))))))
            continue;

        ioctl(fd, UI_SET_EVBIT, i);

        switch (i) {
        case EV_KEY:
            set_evbits(fd, real_fd, EV_KEY, UI_SET_KEYBIT, KEY_MAX);
            break;
        case EV_ABS:
            set_evbits(fd, real_fd, EV_ABS, UI_SET_ABSBIT, ABS_MAX);
            break;
        case EV_REL:
            set_evbits(fd, real_fd, EV_REL, UI_SET_RELBIT, REL_MAX);
            break;
        case EV_MSC:
            set_evbits(fd, real_fd, EV_MSC, UI_SET_MSCBIT, MSC_MAX);
            break;
        case EV_SW:
            set_evbits(fd, real_fd, EV_SW, UI_SET_SWBIT, SW_MAX);
            break;
        case EV_LED:
            set_evbits(fd, real_fd, EV_LED, UI_SET_LEDBIT, LED_MAX);
            break;
        case EV_SND:
            set_evbits(fd, real_fd, EV_SND, UI_SET_SNDBIT, SND_MAX);
            break;
        case EV_FF:
            set_evbits(fd, real_fd, EV_FF, UI_SET_FFBIT, FF_MAX);
            break;
        }
    }

    /* Set device properties (e.g., INPUT_PROP_DIRECT for touchscreens) */
    {
        unsigned long propbits[(INPUT_PROP_MAX + 8 * sizeof(unsigned long) - 1) /
                               (8 * sizeof(unsigned long))];
        memset(propbits, 0, sizeof(propbits));
        if (ioctl(real_fd, EVIOCGPROP(sizeof(propbits)), propbits) >= 0) {
            for (i = 0; i < INPUT_PROP_MAX; i++) {
                if (propbits[i / (8 * sizeof(unsigned long))] &
                    (1UL << (i % (8 * sizeof(unsigned long))))) {
                    ioctl(fd, UI_SET_PROPBIT, i);
                }
            }
        }
    }

    /* Use legacy uinput_user_dev setup (compatible with kernel 4.9) */
    {
        struct uinput_user_dev udev;
        unsigned long absbits[(ABS_MAX + 8 * sizeof(unsigned long) - 1) /
                              (8 * sizeof(unsigned long))];

        memset(&udev, 0, sizeof(udev));

        ioctl(real_fd, EVIOCGNAME(sizeof(real_name)), real_name);
        snprintf(udev.name, UINPUT_MAX_NAME_SIZE, "Filtered %s", real_name);

        if (ioctl(real_fd, EVIOCGID, &real_id) >= 0) {
            udev.id.bustype = real_id.bustype;
            udev.id.vendor = real_id.vendor;
            udev.id.product = real_id.product;
            udev.id.version = real_id.version;
        }

        /* Copy absinfo for each supported absolute axis */
        memset(absbits, 0, sizeof(absbits));
        if (ioctl(real_fd, EVIOCGBIT(EV_ABS, sizeof(absbits)), absbits) >= 0) {
            for (i = 0; i < ABS_MAX; i++) {
                if (absbits[i / (8 * sizeof(unsigned long))] &
                    (1UL << (i % (8 * sizeof(unsigned long))))) {
                    struct input_absinfo absinfo;
                    if (ioctl(real_fd, EVIOCGABS(i), &absinfo) >= 0) {
                        udev.absmin[i] = absinfo.minimum;
                        udev.absmax[i] = absinfo.maximum;
                        udev.absfuzz[i] = absinfo.fuzz;
                        udev.absflat[i] = absinfo.flat;
                    }
                }
            }
        }

        if (write(fd, &udev, sizeof(udev)) != sizeof(udev)) {
            fprintf(stderr, "Error: write uinput_user_dev failed: %s\n",
                    strerror(errno));
            close(fd);
            return -1;
        }
    }

    if (ioctl(fd, UI_DEV_CREATE) < 0) {
        fprintf(stderr, "Error: UI_DEV_CREATE failed: %s\n", strerror(errno));
        close(fd);
        return -1;
    }

    printf("Created virtual device: Filtered %s\n", real_name);

    /* Give Android's InputReader time to discover the new device */
    usleep(500000);

    return fd;
}

static void event_loop(int real_fd, int uinput_fd,
                       int coord_min, int coord_max, int axis)
{
    struct input_event contact_buf[MAX_CONTACT_EVENTS];
    int contact_count = 0;
    int contact_blocked = 0;
    int frame_has_content = 0;
    int coord_code = (axis == FILTER_AXIS_X) ?
                     ABS_MT_POSITION_X : ABS_MT_POSITION_Y;
    unsigned long blocked_total = 0;
    unsigned long forwarded_total = 0;
    struct input_event ev;
    ssize_t wr;

    printf("Filtering %s range [%d, %d]\n",
           axis == FILTER_AXIS_X ? "X" : "Y", coord_min, coord_max);
    printf("Running... (Ctrl+C or SIGTERM to stop)\n");
    fflush(stdout);

    while (running) {
        ssize_t n = read(real_fd, &ev, sizeof(ev));
        if (n != sizeof(ev)) {
            if (n < 0 && errno == EINTR)
                continue;
            if (n < 0)
                fprintf(stderr, "Read error: %s\n", strerror(errno));
            break;
        }

        if (ev.type == EV_SYN && ev.code == SYN_MT_REPORT) {
            /* End of one contact in MT Protocol A */
            if (!contact_blocked) {
                /* Forward all buffered events for this contact */
                int i;
                for (i = 0; i < contact_count; i++) {
                    wr = write(uinput_fd, &contact_buf[i], sizeof(contact_buf[i]));
                    (void)wr;
                }
                wr = write(uinput_fd, &ev, sizeof(ev));
                (void)wr;
                forwarded_total++;
                frame_has_content = 1;
            } else {
                blocked_total++;
            }
            contact_count = 0;
            contact_blocked = 0;

        } else if (ev.type == EV_SYN && ev.code == SYN_REPORT) {
            /* End of frame - only forward if something was forwarded this frame.
             * Sending empty SYN_REPORTs would tell Android "all fingers lifted"
             * on every ghost-only frame (~60Hz), cancelling real touches. */
            if (frame_has_content) {
                wr = write(uinput_fd, &ev, sizeof(ev));
                (void)wr;
            }
            frame_has_content = 0;

        } else if (ev.type == EV_ABS) {
            /* Buffer MT/ABS event for current contact */
            if (contact_count < MAX_CONTACT_EVENTS) {
                contact_buf[contact_count++] = ev;
            }

            /* Check if this contact should be blocked */
            if (ev.code == coord_code) {
                if (ev.value >= coord_min && ev.value <= coord_max) {
                    contact_blocked = 1;
                }
            }
        } else {
            /* Non-ABS events (BTN_TOUCH, KEY_*, etc.)
             * are not part of MT contacts -- forward immediately */
            wr = write(uinput_fd, &ev, sizeof(ev));
            (void)wr;
            frame_has_content = 1;
        }
    }

    printf("\nStopping. Blocked %lu contacts, forwarded %lu contacts.\n",
           blocked_total, forwarded_total);
}

static void print_usage(const char *progname)
{
    fprintf(stderr,
            "Usage: %s <event_device> <coord_min> <coord_max> [options]\n"
            "\n"
            "Grabs a touchscreen device and filters out touch contacts in the\n"
            "specified coordinate range, forwarding all others through a virtual\n"
            "device.\n"
            "\n"
            "Arguments:\n"
            "  event_device  Path to input device (e.g., /dev/input/event0)\n"
            "  coord_min     Lower bound of blocked range (inclusive)\n"
            "  coord_max     Upper bound of blocked range (inclusive)\n"
            "\n"
            "Options:\n"
            "  --axis=x      Filter on X axis (default)\n"
            "  --axis=y      Filter on Y axis\n"
            "  --margin=N    Add N pixels of margin on each side (default: 0)\n"
            "\n"
            "Example (InkPalm 5 with broken row at X=613):\n"
            "  %s /dev/input/event0 608 618\n",
            progname, progname);
}

int main(int argc, char **argv)
{
    const char *device_path;
    int coord_min, coord_max;
    int axis = FILTER_AXIS_X;
    int margin = 0;
    int real_fd, uinput_fd;
    int i;

    if (argc < 4) {
        print_usage(argv[0]);
        return 1;
    }

    device_path = argv[1];
    coord_min = atoi(argv[2]);
    coord_max = atoi(argv[3]);

    /* Parse optional arguments */
    for (i = 4; i < argc; i++) {
        if (strncmp(argv[i], "--axis=", 7) == 0) {
            if (argv[i][7] == 'y' || argv[i][7] == 'Y')
                axis = FILTER_AXIS_Y;
            else
                axis = FILTER_AXIS_X;
        } else if (strncmp(argv[i], "--margin=", 9) == 0) {
            margin = atoi(argv[i] + 9);
        } else {
            fprintf(stderr, "Unknown option: %s\n", argv[i]);
            print_usage(argv[0]);
            return 1;
        }
    }

    coord_min -= margin;
    coord_max += margin;

    if (coord_min > coord_max) {
        fprintf(stderr, "Error: coord_min (%d) > coord_max (%d)\n",
                coord_min, coord_max);
        return 1;
    }

    printf("touch_filter: device=%s range=[%d,%d] axis=%s\n",
           device_path, coord_min, coord_max,
           axis == FILTER_AXIS_X ? "x" : "y");

    signal(SIGINT, signal_handler);
    signal(SIGTERM, signal_handler);

    real_fd = open_input_device(device_path);
    if (real_fd < 0)
        return 1;

    uinput_fd = create_virtual_device(real_fd);
    if (uinput_fd < 0) {
        ioctl(real_fd, EVIOCGRAB, 0);
        close(real_fd);
        return 1;
    }

    event_loop(real_fd, uinput_fd, coord_min, coord_max, axis);

    /* Cleanup */
    printf("Releasing grab and destroying virtual device...\n");
    ioctl(real_fd, EVIOCGRAB, 0);
    ioctl(uinput_fd, UI_DEV_DESTROY);
    close(uinput_fd);
    close(real_fd);
    printf("Done.\n");

    return 0;
}
