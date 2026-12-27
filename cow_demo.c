/*
 * cow_demo: fill some memory, fork children that share it (copy-on-write),
 * then wait. Send SIGUSR1 to make every process check its memory.
 *
 * Usage: ./cow_demo <megabytes> <children>
 */
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/types.h>
#include <unistd.h>

static volatile sig_atomic_t check_now;

static void on_usr1(int sig)
{
	(void)sig;
	check_now = 1;
}

static void check_memory(const unsigned char *mem, size_t size)
{
	size_t i;

	for (i = 0; i < size; i++) {
		if (mem[i] != (unsigned char)(i % 251)) {
			printf("pid %d: memory WRONG at byte %zu\n", getpid(), i);
			return;
		}
	}
	printf("pid %d: memory OK\n", getpid());
}

int main(int argc, char **argv)
{
	struct sigaction sa = { .sa_handler = on_usr1 };
	sigset_t block, old;
	unsigned char *mem;
	size_t size, i;
	int mb, children, c;

	if (argc != 3 || (mb = atoi(argv[1])) <= 0 || (children = atoi(argv[2])) < 0) {
		fprintf(stderr, "usage: %s <megabytes> <children>\n", argv[0]);
		return 1;
	}

	size = (size_t)mb * 1024 * 1024;
	mem = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	if (mem == MAP_FAILED) {
		perror("mmap");
		return 1;
	}
	for (i = 0; i < size; i++)
		mem[i] = (unsigned char)(i % 251);

	/* Block SIGUSR1 until sigsuspend(), so a signal is never missed. */
	sigemptyset(&block);
	sigaddset(&block, SIGUSR1);
	if (sigprocmask(SIG_BLOCK, &block, &old) || sigaction(SIGUSR1, &sa, NULL)) {
		perror("signal setup");
		return 1;
	}

	for (c = 0; c < children; c++) {
		pid_t pid = fork();

		if (pid < 0) {
			perror("fork");
			kill(0, SIGTERM);
			return 1;
		}
		if (pid == 0)
			break;
	}

	printf("pid %d: ready\n", getpid());
	fflush(stdout);

	for (;;) {
		sigsuspend(&old);
		if (check_now) {
			check_now = 0;
			check_memory(mem, size);
			fflush(stdout);
		}
	}
}
