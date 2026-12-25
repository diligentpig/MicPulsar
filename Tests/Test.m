#import <CoreAudio/CoreAudio.h>
#import <Foundation/Foundation.h>
#include <assert.h>
// Substitute only the Core Audio property reader, without opening a live device.
static BOOL active, missing, duplicate, absent;
static OSStatus audioData(AudioObjectID object, const AudioObjectPropertyAddress *address, UInt32 qualifierSize, const void *qualifier, UInt32 *size, void *output) {
    switch(address->mSelector){
        case kAudioHardwarePropertyDevices: {
            AudioDeviceID list[]={100,101,102};
            *size=sizeof(list);
            memcpy(output,list,*size);
            return 0;
        }
        case kAudioDevicePropertyTransportType:
            *(UInt32*)output=object==100?kAudioDeviceTransportTypeVirtual:kAudioDeviceTransportTypeUSB;
            return 0;
        case kAudioDevicePropertyModelUID:
            assert(object!=100);
            *(CFStringRef*)output=CFRetain(!absent && (object==101 || duplicate)?CFSTR("Wireless Mic Rx:2CA3:4011"):CFSTR("other"));
            return 0;
        case kAudioDevicePropertyDeviceIsRunningSomewhere:
            if(missing)return -1;
            *(UInt32*)output=active;
            return 0;
        default:return -1;
    }
}
#define AudioObjectGetPropertyData audioData
#import "../Sources/Receiver.m"
#undef AudioObjectGetPropertyData
static void testAudioGuard(void) {
    assert(MBReceiverIdle());
    active=YES; assert(!MBReceiverIdle()); active=NO;
    missing=YES; assert(!MBReceiverIdle()); missing=NO;
    duplicate=YES; assert(!MBReceiverIdle()); duplicate=NO;
    absent=YES; assert(!MBReceiverIdle());
    puts("PASS: virtual device ignored, idle accepted, active, unknown, duplicate and missing audio rejected");
}

static NSMutableData *packet(int kind,int size){
    NSMutableData *d=[NSMutableData dataWithLength:size];
    uint8_t *p=d.mutableBytes;
    p[0]=85;p[1]=size&255;p[2]=4|(size>>8);p[3]=crc(p,3,0x77,0x8c);
    p[4]=0x5a;p[5]=2;p[9]=0x5b;p[10]=p[11]=3;p[14]=kind;p[12]=size-16;p[13]=(size-16)>>8;
    return d;
}
static void finish(NSMutableData *d){
    uint8_t *p=d.mutableBytes;int n=(int)d.length;
    int c=crc(p,n-2,0x3692,0x8408);p[n-2]=c;p[n-1]=c>>8;
}
int main(){@autoreleasepool{
    testAudioGuard();
    for(int mask=0;mask<16;mask++)for(int g=0;g<8;g++) {
        NSMutableData *d=packet(3,54+32*__builtin_popcount(mask));
        uint8_t *p=d.mutableBytes;p[44]=mask;int k=52;
        for(int unit=1;unit<=8;unit*=2)if(mask&unit){
            p[k]=2;p[k+1]=unit;p[k+5]=26;p[k+7]=0x20+4*g+(unit==2?2:0);k+=32;
        }
        finish(d);
        for(int a=1;a<d.length;a++)@autoreleasepool{
            NSMutableDictionary *models=[NSMutableDictionary dictionary];
            NSMutableArray *out=[NSMutableArray array];
            NSMutableData *s=[NSMutableData dataWithBytes:"xx" length:2];[s appendBytes:d.bytes length:a];
            ingest(s,models,out,nil);assert(!out.count);[s appendBytes:(const uint8_t*)d.bytes+a length:d.length-a];
            ingest(s,models,out,nil);assert(out.count==1);
            NSArray *v=pack(out.lastObject,models,nil)[@"tx"];assert(v.count==__builtin_popcount(mask));
            for(NSDictionary *t in v){
                assert([t[@"gauge"] intValue]==g);assert([t[@"charging"] boolValue]==([t[@"id"] intValue]==2));
            }
        }
        p[33]^=1;
        NSMutableArray *out=[NSMutableArray array];ingest(d,[NSMutableDictionary dictionary],out,nil);assert(!out.count);
    }
    // The slots on a shared receiver can report different charge levels and flags.
    for(int g=0;g<8;g++)for(int h=0;h<8;h++)for(int c=0;c<4;c++) {
        NSMutableData *d=packet(3,54+64);
        uint8_t *p=d.mutableBytes;p[44]=3;
        for(int i=0;i<2;i++) {
            int k=52+i*32;
            p[k]=2;p[k+1]=1<<i;p[k+5]=26;
            p[k+7]=0x20+4*(i?h:g)+((c&(1<<i))?2:0);
        }
        finish(d);
        NSMutableArray *frames=[NSMutableArray array];
        NSMutableDictionary *models=[@{@1:@"DJI Mic Mini 2", @2:@"DJI Mic Mini 2"} mutableCopy];
        ingest(d,models,frames,nil);
        assert(frames.count==1);
        NSArray *v=pack(frames.lastObject,models,nil)[@"tx"];
        assert(v.count==2);
        for(int i=0;i<2;i++) {
            assert([v[i][@"id"] intValue]==i+1);
            assert([v[i][@"gauge"] intValue]==(i?h:g));
            assert([v[i][@"charging"] boolValue]==!!(c&(1<<i)));
        }
    }
    puts("PASS: 256 independent dual transmitter levels and charging flags");
    for(NSString *name in @[@"DJI Mic Mini",@"DJI Mic Mini 2",@"DJI Mic Mini 2S",@"DJI Mic 3"]){
        int n=(int)name.length;NSMutableData *d=packet(1,16+24+6+n);
        uint8_t *p=d.mutableBytes;p[19]=18;p[38]=6;p[39]=1;p[43]=n;memcpy(p+44,name.UTF8String,n);finish(d);
        NSMutableDictionary *models=[NSMutableDictionary dictionary];ingest(d,models,[NSMutableArray array],nil);assert([models[@1] isEqual:name]);
    }
    assert([modelName(@"DJI MIC MINI 2s TX") isEqual:@"DJI Mic Mini 2S"]);
    assert([modelName(@"DJI Mic Mini 1") isEqual:@"DJI Mic Mini"]);
    assert(!modelName(@"Wireless Mic Rx"));
    // Mixed kit, different receiver name, unrelated firmware TLVs and a short final fragment.
    NSArray *nameList=@[@"DJI Mic Mini 2",@"DJI Mic Mini",@"DJI Mic Mini 2S",@"DJI Mic Mini 2"];
    NSArray *ids=@[@0,@1,@2,@4];
    int len=16;
    for(NSString *nm in nameList)len+=24+6+(int)nm.length;
    NSMutableData *mixed=packet(1,len);
    uint8_t *b=mixed.mutableBytes;int k=14;
    for(int j=0;j<4;j++){
        b[k]=1;b[k+1]=[ids[j] intValue];b[k+5]=18;k+=24;
        NSString *nm=nameList[j];
        b[k]=6;b[k+1]=[ids[j] intValue];b[k+5]=nm.length;
        memcpy(b+k+6,nm.UTF8String,nm.length);k+=6+nm.length;
    }
    finish(mixed);
    NSMutableDictionary *models=[NSMutableDictionary dictionary];
    NSMutableArray *results=[NSMutableArray array];
    NSMutableData *stream=[NSMutableData dataWithBytes:b length:len-2];
    ingest(stream,models,results,nil);assert(models.count==0);
    [stream appendBytes:b+len-2 length:2];ingest(stream,models,results,nil);
    assert(models.count==3 && !models[@0]);
    NSDictionary *kit=pack(@{@1:@4,@2:@8,@4:@24},models,nil);
    for(int j=0;j<3;j++)assert([kit[@"tx"][j][@"model"] isEqual:nameList[j+1]]);
    NSDictionary *missing=pack(@{@8:@24},models,nil);
    assert([missing[@"tx"][0][@"model"] containsString:@"未知"]);
    NSMutableDictionary *idsBySlot=[NSMutableDictionary dictionary];
    k=14;
    for(int j=0;j<4;j++){
        b[k+6]=0; b[k+7]=11; b[k+8]=3; b[k+9]=2;
        memcpy(b+k+10,"SAMPLE00000000",14);
        b[k+23]='A'+j;
        k+=24+6+(int)[nameList[j] length];
    }
    finish(mixed);
    ingest([mixed mutableCopy],models,results,idsBySlot);
    assert(idsBySlot.count==4);
    assert([idsBySlot[@1][@"serial"] isEqual:@"SAMPLE0000000B"]);
    assert([idsBySlot[@1][@"firmware"] isEqual:@"02.03.11.00"]);
    NSDictionary *cells=@{@1:@4,@2:@8,@4:@24};
    NSDictionary *public=pack(cells,models,nil);
    assert(!public[@"receiver"] && !public[@"tx"][2][@"serial"] && !public[@"tx"][2][@"firmware"]);
    NSDictionary *detailed=pack(cells,models,idsBySlot);
    assert([detailed[@"receiver"][@"serial"] isEqual:@"SAMPLE0000000A"]);
    assert([detailed[@"tx"][2][@"serial"] isEqual:@"SAMPLE0000000D"]);
    assert(!detailed[@"tx"][0][@"serial"] && !detailed[@"tx"][1][@"serial"]);
    assert(!pack(@{@4:@24},models,idsBySlot)[@"tx"][0][@"serial"]);
    assert([pack(@{},models,idsBySlot)[@"receiver"] isEqual:idsBySlot[@0]]);
    NSMutableData *empty=packet(3,54);
    finish(empty);
    ingest(empty,models,[NSMutableArray array],idsBySlot);
    assert(!models.count && idsBySlot.count==1 && idsBySlot[@0]);
    ingest([mixed mutableCopy],models,results,idsBySlot);
    assert(models.count==3 && idsBySlot.count==4);
    // Corrupt or truncated identity data must not carry over previous metadata.
    b[19]=255;
    finish(mixed);
    ingest([mixed mutableCopy],models,results,idsBySlot);
    assert(!idsBySlot.count && !models.count);
    b[19]=18;
    memset(b+24,'0',14);
    finish(mixed);
    ingest([mixed mutableCopy],models,results,idsBySlot);
    assert(!idsBySlot[@0] && idsBySlot.count==3);
    memcpy(b+24,"SAMPLE0000000A",14);
    b[14+23]='B';
    finish(mixed);
    ingest([mixed mutableCopy],models,results,idsBySlot);
    assert(idsBySlot.count==0);
    puts("PASS: separate RX/TX identity, firmware, private CLI, collision rejection");
    NSMutableData *old=packet(0,70);uint8_t *p=old.mutableBytes;p[11]=0;
    int start=crc(p,68,0,0x8408);
    for(unsigned a=0;a<65536;a++){p[68]=a;p[69]=a>>8;if(crc(p+68,2,start,0x8408)==0xbb01)break;}
    assert(ingest(old,models,results,nil));assert(!results.count);
    puts("PASS: 128 combinations, split frames, CRC, 3 Minis, Mic 3, mixed kit, unknown and legacy.");
}}
