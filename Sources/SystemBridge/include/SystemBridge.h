#include <stdint.h>
typedef struct { uint64_t user, system, idle, nice; } NSCore;
int ns_cpu(NSCore *cores, int capacity);
NSCore ns_cpu_total(void);
typedef struct { uint64_t total, apps, wired, compressed, free, swap; int pressure; } NSMemory;
NSMemory ns_memory(void);
uint64_t ns_footprint(int pid);
typedef struct { char name[16]; uint64_t received, sent; } NSInterface;
int ns_network(NSInterface *interfaces, int capacity);
// Hottest die sensor of the chip in °C; 0 when the Mac reports none.
double ns_temperature(void);
// The fastest fan's speed in revolutions per minute; 0 when every fan is still or the Mac has none.
double ns_fan_rpm(void);
