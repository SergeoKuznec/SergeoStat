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
