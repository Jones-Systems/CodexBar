#define _GNU_SOURCE
#include <time.h>
#include <sys/time.h>
#include <stdlib.h>
#include <unistd.h>
#include <sys/syscall.h>
static long off(void){static long o=0;static int i=0;if(!i){char*e=getenv("FT_OFF");o=e?atol(e):0;i=1;}return o;}
int clock_gettime(clockid_t c, struct timespec*t){int r=syscall(SYS_clock_gettime,c,t);if(!r&&(c==CLOCK_REALTIME||c==CLOCK_REALTIME_COARSE))t->tv_sec+=off();return r;}
int gettimeofday(struct timeval*t,void*z){struct timespec s;clock_gettime(CLOCK_REALTIME,&s);t->tv_sec=s.tv_sec;t->tv_usec=s.tv_nsec/1000;return 0;}
time_t time(time_t*p){struct timespec s;clock_gettime(CLOCK_REALTIME,&s);if(p)*p=s.tv_sec;return s.tv_sec;}
