#include "moonshine-c-api.h"
#include <libproc.h>
#include <unistd.h>
#include <malloc/malloc.h>
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <fstream>
#include <vector>
void memory(const char* stage) { rusage_info_v0 u{}; proc_pid_rusage(getpid(),RUSAGE_INFO_V0,(rusage_info_t*)&u);printf("NATIVE_MEMORY stage=%s resident=%llu footprint=%llu\n",stage,u.ri_resident_size,u.ri_phys_footprint);fflush(stdout); }
void check(int code) { if(code<0) { fprintf(stderr,"native code=%d\n",code);exit(1); } }
int main(int argc,char**argv) {
 if(argc!=3)return 2;
 std::ifstream f(argv[2],std::ios::binary);f.seekg(44);std::vector<float> pcm;int16_t sample;while(f.read((char*)&sample,2))pcm.push_back((float)sample/32768.f);
 if(pcm.empty())return 3;
 memory("baseline");
 moonshine_option_t option{"return_audio_data","false"};
 int model=moonshine_load_transcriber_from_files(argv[1],5,&option,1,30000);check(model);memory("model_ready");
 for(int n=0;n<8;n++) {
  int stream=moonshine_create_stream(model,0);check(stream);check(moonshine_start_stream(model,stream));
  for(size_t i=0;i<pcm.size();i+=3200) {
   check(moonshine_transcribe_add_audio_to_stream(model,stream,pcm.data()+i,std::min((size_t)3200,pcm.size()-i),16000,0));
   if((i/3200)%3==2){transcript_t *t=nullptr;check(moonshine_transcribe_stream(model,stream,0,&t));}
  }
  check(moonshine_stop_stream(model,stream));transcript_t*t=nullptr;check(moonshine_transcribe_stream(model,stream,1,&t));check(moonshine_free_stream(model,stream));
  char label[40];snprintf(label,sizeof(label),"after_stream_%d",n);memory(label);
 }
 moonshine_free_transcriber(model);memory("model_freed");sleep(2);memory("settled");
 auto released=malloc_zone_pressure_relief(nullptr,0);printf("DIAGNOSTIC_RELIEF bytes=%zu\n",released);memory("after_allocator_relief");
}
