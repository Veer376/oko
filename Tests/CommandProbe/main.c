// Test-only process fixture. Never linked into Oko; copied into each test's temporary work folder.
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <netinet/in.h>
#include <unistd.h>

extern char **environ;
static volatile sig_atomic_t stopping = 0;
static void stop(int signal) { stopping = 1; }
static void wait_child(pid_t child) {
    while (waitpid(child, NULL, 0) < 0 && errno == EINTR) {}
}
static void write_all(int fd, const void *data, size_t length) {
    const char *cursor = data;
    while (length) {
        ssize_t n = write(fd, cursor, length);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) _exit(90);
        cursor += n; length -= n;
    }
}
int main(int argc, char **argv) {
    if (argc < 2) return 2;
    if (!strcmp(argv[1], "inspect")) {
        for (char **entry = environ; *entry; ++entry) printf("env:%s\n", *entry);
        for (int fd = 0; fd < getdtablesize(); fd++) if (fcntl(fd, F_GETFD) >= 0) printf("fd:%d\n", fd);
        return 0;
    }
    if (!strcmp(argv[1], "connect")) {
        int fd = socket(AF_INET, SOCK_STREAM, 0);
        if (fd < 0) return 10;
        struct sockaddr_in address = { .sin_family = AF_INET, .sin_port = htons(atoi(argv[2])), .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
        int result = connect(fd, (struct sockaddr *)&address, sizeof(address));
        close(fd); return result == 0 ? 0 : 11;
    }
    if (!strcmp(argv[1], "escape")) {
        pid_t child = fork();
        if (child < 0) return 12;
        if (!child) {
            if (setsid() < 0) _exit(13);
            int fd = open(argv[2], O_CREAT | O_WRONLY, 0600);
            if (fd >= 0) { close(fd); _exit(14); }
            _exit(errno == EPERM || errno == EACCES ? 0 : 15);
        }
        int status; while (waitpid(child, &status, 0) < 0 && errno == EINTR) {}
        return WIFEXITED(status) ? WEXITSTATUS(status) : 16;
    }
    if (!strcmp(argv[1], "tree")) {
        signal(SIGTERM, stop);
        pid_t root = getpid();
        pid_t child = fork();
        if (child < 0) return 17;
        if (!child) {
            pid_t grandchild = fork();
            if (grandchild < 0) _exit(18);
            if (!grandchild) {
                printf("ready-output\n"); fflush(stdout);
                FILE *ready = fopen(argv[2], "w");
                if (!ready) _exit(19);
                fprintf(ready, "%d %d %d", root, getppid(), getpid()); fclose(ready);
                while (!stopping) usleep(1000);
                _exit(0);
            }
            while (!stopping) usleep(1000);
            wait_child(grandchild); _exit(0);
        }
        while (!stopping) usleep(1000);
        wait_child(child); return 0;
    }
    if (!strcmp(argv[1], "ignore-term")) {
        signal(SIGTERM, SIG_IGN);
        printf("before-timeout\n"); fflush(stdout);
        for (;;) pause();
    }
    if (!strcmp(argv[1], "flood")) {
        size_t count = strtoul(argv[2], NULL, 10);
        pid_t child = fork();
        if (child < 0) return 20;
        int fd = child ? STDOUT_FILENO : STDERR_FILENO;
        char chunk[8192]; memset(chunk, child ? 'o' : 'e', sizeof(chunk));
        write_all(fd, "HEAD", 4);
        for (size_t sent = 0; sent < count;) {
            size_t n = count - sent < sizeof(chunk) ? count - sent : sizeof(chunk);
            write_all(fd, chunk, n); sent += n;
        }
        write_all(fd, "TAIL", 4);
        if (child) wait_child(child);
        return 0;
    }
    if (!strcmp(argv[1], "invalid-utf8")) {
        unsigned char data[] = {'a', 0xff, 'b', 0xc3, 0xa9, '\n'};
        write_all(1, data, sizeof(data)); return 0;
    }
    return 2;
}
