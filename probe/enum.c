#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <IOKit/IOKitLib.h>
#define CMD_CALL 2
#define CMD_RD 5
#define CMD_RIDX 8
#define CMD_RINFO 9
typedef struct { char major,minor,build,reserved[1]; uint16_t release; } V;
typedef struct { uint16_t version,length; uint32_t cpu,gpu,mem; } P;
typedef struct { uint32_t dataSize,dataType; char attrs; } KI;
typedef char B[32];
typedef struct { uint32_t key; V vers; P pl; KI info; char result,status,data8; uint32_t data32; B bytes; } KD;
static io_connect_t c;
static int call(KD*i,KD*o){size_t s=sizeof(KD);return IOConnectCallStructMethod(c,CMD_CALL,i,sizeof(*i),o,&s)?-1:0;}
static uint32_t k2u(const char*s){return (uint32_t)(uint8_t)s[0]<<24|(uint32_t)(uint8_t)s[1]<<16|(uint32_t)(uint8_t)s[2]<<8|(uint8_t)s[3];}
static void u2k(uint32_t k,char*o){o[0]=k>>24;o[1]=k>>16;o[2]=k>>8;o[3]=k;o[4]=0;}
static int rd(uint32_t key,KI*info,uint8_t*b){KD i,o;memset(&i,0,sizeof i);i.key=key;i.data8=CMD_RINFO;if(call(&i,&o)||o.result)return-1;*info=o.info;memset(&i,0,sizeof i);i.key=key;i.info=*info;i.data8=CMD_RD;if(call(&i,&o)||o.result)return-1;memcpy(b,o.bytes,32);return 0;}
static double dec(uint32_t dt,const uint8_t*b){char t[5]={dt>>24,dt>>16,dt>>8,dt,0};
 if(!strcmp(t,"flt ")){uint8_t r[4]={b[0],b[1],b[2],b[3]};float f;memcpy(&f,r,4);return f;}
 if(!strcmp(t,"fpe2"))return (double)((b[0]<<8)|b[1])/4.0;
 if(!strcmp(t,"sp78"))return (double)(int16_t)((b[0]<<8)|b[1])/256.0;
 if(!strcmp(t,"ui8 "))return b[0]; if(!strcmp(t,"ui16"))return (b[0]<<8)|b[1];
 if(!strcmp(t,"ui32"))return (double)((uint32_t)b[0]<<24|(uint32_t)b[1]<<16|(uint32_t)b[2]<<8|b[3]);
 return (b[0]<<8)|b[1];}
int main(){
 io_service_t s=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("AppleSMC"));
 if(!s||IOServiceOpen(s,mach_task_self(),0,&c)){fprintf(stderr,"open failed\n");return 1;}
 KI info;uint8_t b[32]={0};
 if(rd(k2u("#KEY"),&info,b)){fprintf(stderr,"#KEY failed\n");return 1;}
 uint32_t n=(b[0]<<24)|(b[1]<<16)|(b[2]<<8)|b[3];
 printf("key count=%u\n",n);fflush(stdout);
 for(uint32_t i=0;i<n;i++){KD in,o;memset(&in,0,sizeof in);memset(&o,0,sizeof o);in.data8=CMD_RIDX;in.data32=i;
  if(call(&in,&o))continue;char ks[5];u2k(o.key,ks);
  if(ks[0]!='T'&&ks[0]!='F'&&ks[0]!='V')continue;
  KI inf;uint8_t bb[32]={0};if(rd(o.key,&inf,bb))continue;
  char t[5]={inf.dataType>>24,inf.dataType>>16,inf.dataType>>8,inf.dataType,0};
  printf("%-4s type=%-4s size=%u val=%.4f\n",ks,t,inf.dataSize,dec(inf.dataType,bb));fflush(stdout);}
 return 0;}
