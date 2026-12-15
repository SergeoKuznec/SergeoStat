#include "SystemBridge.h"
#include <mach/mach.h>
#include <mach/processor_info.h>
#include <sys/sysctl.h>
#include <sys/resource.h>
#include <libproc.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <net/route.h>
#include <stdlib.h>
#include <string.h>
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/hidsystem/IOHIDEventSystemClient.h>
#include <IOKit/hidsystem/IOHIDServiceClient.h>
int ns_cpu(NSCore *cores, int capacity) {
    natural_t count = 0; processor_info_array_t info; mach_msg_type_number_t size = 0;
    if (host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &size) != KERN_SUCCESS) return 0;
    int n = count < capacity ? count : capacity;
    for (int i=0;i<n;i++) { integer_t *p=info+i*CPU_STATE_MAX; cores[i]=(NSCore){(uint32_t)p[CPU_STATE_USER],(uint32_t)p[CPU_STATE_SYSTEM],(uint32_t)p[CPU_STATE_IDLE],(uint32_t)p[CPU_STATE_NICE]}; }
    vm_deallocate(mach_task_self(), (vm_address_t)info, size*sizeof(integer_t)); return n;
}
NSCore ns_cpu_total(void) {
    host_cpu_load_info_data_t info={0};mach_msg_type_number_t count=HOST_CPU_LOAD_INFO_COUNT;
    if(host_statistics(mach_host_self(),HOST_CPU_LOAD_INFO,(host_info_t)&info,&count)!=KERN_SUCCESS)return (NSCore){0};
    return (NSCore){info.cpu_ticks[CPU_STATE_USER],info.cpu_ticks[CPU_STATE_SYSTEM],info.cpu_ticks[CPU_STATE_IDLE],info.cpu_ticks[CPU_STATE_NICE]};
}
NSMemory ns_memory(void) {
    NSMemory m={0}; size_t size=sizeof(m.total); sysctlbyname("hw.memsize", &m.total, &size, NULL, 0);
    vm_statistics64_data_t vm={0}; mach_msg_type_number_t count=HOST_VM_INFO64_COUNT;
    if (host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&vm, &count)==KERN_SUCCESS) {
        vm_size_t page; host_page_size(mach_host_self(), &page);
        m.apps=(vm.internal_page_count > vm.purgeable_count ? vm.internal_page_count-vm.purgeable_count:0)*page;
        m.wired=vm.wire_count*page; m.compressed=vm.compressor_page_count*page;
        uint64_t used=m.apps+m.wired+m.compressed; m.free=m.total>used?m.total-used:0;
    }
    struct xsw_usage swap={0}; size=sizeof(swap); if(sysctlbyname("vm.swapusage",&swap,&size,NULL,0)==0)m.swap=swap.xsu_used;
    size=sizeof(m.pressure); if(sysctlbyname("kern.memorystatus_vm_pressure_level",&m.pressure,&size,NULL,0)!=0)m.pressure=0;
    return m;
}
uint64_t ns_footprint(int pid) { struct rusage_info_v2 usage={0}; if(proc_pid_rusage(pid,RUSAGE_INFO_V2,(rusage_info_t*)&usage)==0)return usage.ri_phys_footprint; return 0; }
int ns_network(NSInterface *interfaces, int capacity) {
    int mib[]={CTL_NET,PF_ROUTE,0,0,NET_RT_IFLIST2,0};size_t length=0;int n=0;
    if(sysctl(mib,6,NULL,&length,NULL,0)!=0)return 0;
    char *buffer=malloc(length);if(!buffer)return 0;
    if(sysctl(mib,6,buffer,&length,NULL,0)==0) {
        for(char *p=buffer;p<buffer+length && n<capacity;) {
            struct if_msghdr *header=(struct if_msghdr*)p;
            if(!header->ifm_msglen || p+header->ifm_msglen>buffer+length)break;
            if(header->ifm_type==RTM_IFINFO2) { struct if_msghdr2 *m=(struct if_msghdr2*)p;
                char name[IF_NAMESIZE]={0};
                if(if_indextoname(m->ifm_index, name) && name[0] == 'e' && name[1] == 'n' && (m->ifm_flags&IFF_UP)) {
                    memcpy(interfaces[n].name, name, sizeof(interfaces[n].name));
                    interfaces[n].received=m->ifm_data.ifi_ibytes;interfaces[n].sent=m->ifm_data.ifi_obytes;n++;
                }
            };p+=header->ifm_msglen;
        }
    };free(buffer);return n;
}

// Apple publishes no API for the chip's sensors: these HID event calls are exported by IOKit but not declared.
typedef struct __IOHIDEvent *NSHIDEvent;
extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef);
extern int IOHIDEventSystemClientSetMatching(IOHIDEventSystemClientRef, CFDictionaryRef);
extern NSHIDEvent IOHIDServiceClientCopyEvent(IOHIDServiceClientRef, int64_t, int32_t, int64_t);
extern double IOHIDEventGetFloatValue(NSHIDEvent, int32_t);

double ns_temperature(void) {
    // Kept between calls; only the collector queue comes here.
    static IOHIDEventSystemClientRef client;
    static CFArrayRef sensors;
    if (!sensors) {
        int page = 0xff00, usage = 5;
        CFNumberRef pageNumber = CFNumberCreate(NULL, kCFNumberIntType, &page), usageNumber = CFNumberCreate(NULL, kCFNumberIntType, &usage);
        const void *keys[] = { CFSTR("PrimaryUsagePage"), CFSTR("PrimaryUsage") }, *values[] = { pageNumber, usageNumber };
        CFDictionaryRef matching = CFDictionaryCreate(NULL, keys, values, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        if (!client) client = IOHIDEventSystemClientCreate(NULL);
        if (client) { IOHIDEventSystemClientSetMatching(client, matching); sensors = IOHIDEventSystemClientCopyServices(client); }
        CFRelease(matching); CFRelease(pageNumber); CFRelease(usageNumber);
        if (!sensors) return 0;
    }
    double hottest = 0;
    for (CFIndex i = 0; i < CFArrayGetCount(sensors); i++) {
        IOHIDServiceClientRef sensor = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(sensors, i);
        CFTypeRef name = IOHIDServiceClientCopyProperty(sensor, CFSTR("Product"));
        // "PMU tdie…" are the chip itself; the rest are the battery, the storage and unused channels.
        int die = name && CFGetTypeID(name) == CFStringGetTypeID() && CFStringFind(name, CFSTR("tdie"), 0).location != kCFNotFound;
        if (name) CFRelease(name);
        if (!die) continue;
        NSHIDEvent event = IOHIDServiceClientCopyEvent(sensor, 15, 0, 0);
        if (!event) continue;
        double value = IOHIDEventGetFloatValue(event, 15 << 16);
        CFRelease(event);
        if (value > hottest && value < 150) hottest = value;
    }
    return hottest;
}

// MARK: - Fans, read from the system management controller

typedef struct { uint8_t major, minor, build, reserved; uint16_t release; } NSSMCVersion;
typedef struct { uint16_t version, length; uint32_t cpuPLimit, gpuPLimit, memPLimit; } NSSMCLimit;
typedef struct { uint32_t dataSize, dataType; uint8_t dataAttributes; } NSSMCInfo;
typedef struct { uint32_t key; NSSMCVersion vers; NSSMCLimit limit; NSSMCInfo info; uint8_t result, status, data8; uint32_t data32; uint8_t bytes[32]; } NSSMCCall;

static uint32_t ns_smc_key(const char *s) { return ((uint32_t)s[0] << 24) | ((uint32_t)s[1] << 16) | ((uint32_t)s[2] << 8) | (uint32_t)s[3]; }

// One key; the value's bytes, or 0 when the key is missing.
static int ns_smc_read(io_connect_t connection, const char *key, uint8_t *bytes, uint32_t *type) {
    NSSMCCall in, out; size_t size = sizeof(NSSMCCall);
    memset(&in, 0, sizeof in); memset(&out, 0, sizeof out);
    in.key = ns_smc_key(key); in.data8 = 9;
    if (IOConnectCallStructMethod(connection, 2, &in, sizeof in, &out, &size) != KERN_SUCCESS || out.result != 0) return 0;
    in.info.dataSize = out.info.dataSize; *type = out.info.dataType; in.data8 = 5;
    memset(&out, 0, sizeof out); size = sizeof(NSSMCCall);
    if (IOConnectCallStructMethod(connection, 2, &in, sizeof in, &out, &size) != KERN_SUCCESS || out.result != 0) return 0;
    memcpy(bytes, out.bytes, 32);
    return 1;
}

double ns_fan_level(void) {
    // Kept between calls; only the collector queue comes here.
    static io_connect_t connection;
    static int failed;
    if (failed) return 0;
    if (!connection) {
        io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
        if (!service || IOServiceOpen(service, mach_task_self(), 0, &connection) != KERN_SUCCESS) { failed = 1; if (service) IOObjectRelease(service); return 0; }
        IOObjectRelease(service);
    }
    uint8_t bytes[32]; uint32_t type;
    if (!ns_smc_read(connection, "FNum", bytes, &type) || bytes[0] == 0) return 0;
    int count = bytes[0] > 4 ? 4 : bytes[0];
    double fastest = 0;
    for (int i = 0; i < count; i++) {
        char key[5] = { 'F', (char)('0' + i), 'A', 'c', 0 };
        if (!ns_smc_read(connection, key, bytes, &type) || type != ns_smc_key("flt ")) continue;
        float value; memcpy(&value, bytes, 4);
        if (value < 100 || value > 20000) continue;
        // Against this fan's own range: a fan idling at its lowest speed is not cooling anything yet.
        key[2] = 'M'; key[3] = 'n'; float low = 0, high = 0;
        if (ns_smc_read(connection, key, bytes, &type) && type == ns_smc_key("flt ")) memcpy(&low, bytes, 4);
        key[3] = 'x';
        if (ns_smc_read(connection, key, bytes, &type) && type == ns_smc_key("flt ")) memcpy(&high, bytes, 4);
        double level = high > low ? (value - low) / (high - low) : (value > 2500 ? 1 : 0);
        if (level < 0) level = 0;
        if (level > 1) level = 1;
        if (level > fastest) fastest = level;
    }
    return fastest;
}
