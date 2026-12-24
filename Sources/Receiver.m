#import "Receiver.h"
#import <IOKit/IOKitLib.h>
#import <IOUSBHost/IOUSBHost.h>

// MicPulsar uses only the vendor interface. No output pipes, HID reports or audio data.
// Protocol references and assumptions are listed in docs/Development.md.
static io_service_t findDevice(int *pid) {
    for (NSNumber *product in @[@0x4011,@0x4015,@0x4115]) {
        NSMutableDictionary *m=CFBridgingRelease(IOServiceMatching("IOUSBHostInterface"));
        m[@"IOPropertyMatch"]=@{@"idVendor":@0x2ca3,@"idProduct":product,@"bInterfaceNumber":product.intValue==0x4011?@6:@4,@"bInterfaceClass":@255};
        io_service_t s=IOServiceGetMatchingService(kIOMainPortDefault,(__bridge_retained CFDictionaryRef)m);
        if(s){ *pid=product.intValue;return s; }
    }
    return 0;
}
uint64_t MBPresence(void) {
    int pid=0; uint64_t value=0;
    io_service_t s=findDevice(&pid);
    if(s){IORegistryEntryGetRegistryEntryID(s,&value);IOObjectRelease(s);}
    return value;
}
static int crc(const uint8_t *p,int n,int a,int poly){
    for(int i=0;i<n;i++){ a^=p[i]; for(int j=0;j<8;j++) a=(a>>1)^((a&1)?poly:0); }
    return a;
}
// Use transmitter identity fields only. USB product IDs can be shared across models.
static NSString *modelName(NSString *name) {
    if(!name.length || [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound)return nil;
    NSString *key=[[name.uppercaseString stringByReplacingOccurrencesOfString:@" " withString:@""] stringByReplacingOccurrencesOfString:@"-" withString:@""];
    if([key hasSuffix:@"TX"])key=[key substringToIndex:key.length-2];
    NSDictionary *minis=@{@"DJIMICMINI":@"DJI Mic Mini", @"DJIMICMINI1":@"DJI Mic Mini",
                           @"DJIMICMINI2":@"DJI Mic Mini 2", @"DJIMICMINI2S":@"DJI Mic Mini 2S"};
    if(minis[key])return minis[key];
    return [name hasPrefix:@"DJI Mic"] ? name : nil;
}
// Old v1 reports do not contain a reliable model or battery value.
static BOOL legacy(const uint8_t *p, int size) {
    return (size==56||size==70||size==84) && p[4]==0x5a && p[5]==2 &&
        !p[8] && p[9]==0x5b && p[10]==3 && !p[11] && crc(p,size,0,0x8408)==0xbb01;
}
// The Mini 2 reports a little-endian firmware version and a 14-byte
// serial. Unit 0 identifies the receiver, not a transmitter.
static NSDictionary *identity(const uint8_t *fw) {
    NSString *sn=[[NSString alloc] initWithBytes:fw+4 length:14 encoding:NSASCIIStringEncoding];
    if(!sn || [sn rangeOfString:@"^[A-Za-z0-9]{14}$" options:NSRegularExpressionSearch].location==NSNotFound)return nil;
    // Ignore placeholders such as 00000000000000.
    if([sn isEqualToString:[@"" stringByPaddingToLength:14 withString:[sn substringToIndex:1] startingAtIndex:0]])return nil;
    NSMutableDictionary *result=[@{@"serial":sn} mutableCopy];
    if((fw[0]|fw[1]|fw[2]|fw[3]) && (fw[0]&fw[1]&fw[2]&fw[3])!=255)
        result[@"firmware"]=[NSString stringWithFormat:@"%02u.%02u.%02u.%02u",fw[3],fw[2],fw[1],fw[0]];
    return result;
}

// Parse validated DUML v2 frames. Unit addresses 1,2,4,8 are bit flags.
static NSDictionary *frame(const uint8_t *p, int n, NSMutableDictionary *models, NSMutableDictionary *identities) {
    if (n<22 || p[8] || p[9]!=0x5b || p[10]!=3 || p[11]!=3 ||
        p[12]+256*p[13]!=n-16) return nil;
    if(p[14]==1){
        NSMutableDictionary *found=[NSMutableDictionary dictionary], *devices=[NSMutableDictionary dictionary];
        [models removeAllObjects];
        [identities removeAllObjects];
        NSMutableSet *addresses=[NSMutableSet set], *seen=[NSMutableSet set];
        BOOL conflict=NO;
        for(int k=14;k<n-2;){
            if(k+6>n-2)return nil;
            int size=p[k+5], unit=p[k+1];
            if(k+6+size>n-2)return nil;
            if(identities && p[k]==1 && (unit==0||unit==1||unit==2||unit==4||unit==8)){
                if([addresses containsObject:@(unit)])conflict=YES;
                [addresses addObject:@(unit)];
                NSDictionary *info=size==18 ? identity(p+k+6) : nil;
                if(info){
                    NSString *sn=info[@"serial"];
                    if([seen containsObject:sn])conflict=YES;
                    [seen addObject:sn];
                    devices[@(unit)]=info;
                }
            }
            if(p[k]==6 && unit && size>0 && size<=48){
                NSString *name=[[NSString alloc] initWithBytes:p+k+6 length:size encoding:NSASCIIStringEncoding];
                name=[name stringByTrimmingCharactersInSet:NSCharacterSet.controlCharacterSet];
                name=[name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                NSString *label=modelName(name);
                if(label && (unit==1 || unit==2 || unit==4 || unit==8)){
                    if(found[@(unit)])conflict=YES;
                    found[@(unit)]=label;
                }
            }
            k+=size+6;
        }
        if(!conflict)[identities addEntriesFromDictionary:devices];
        [models addEntriesFromDictionary:found];return nil;
    }
    if(p[14]!=3 || n<54 || n>182 || (n-54)%32)return nil;
    unsigned mask=0;
    NSMutableDictionary *cells=[NSMutableDictionary dictionary];
    for(int k=52;k<n-2;k+=32){
        unsigned unit=p[k+1];
        if(p[k]!=2 || !(unit==1||unit==2||unit==4||unit==8) || (unit&mask) || p[k+5]!=26)return nil;
        mask|=unit;
        cells[@(unit)]=@(p[k+7]&0x1e);
    }
    if(mask!=(p[44]&15))return nil;
    return cells;
}
static BOOL ingest(NSMutableData *stream, NSMutableDictionary *models, NSMutableArray *results, NSMutableDictionary *identities){
    BOOL old=NO;
    const uint8_t *b=stream.bytes;int n=(int)stream.length,i=0;
    while(i+4<=n){
        if(b[i]!=0x55 || (b[i+2]&0xfc)!=4 || crc(b+i,3,0x77,0x8c)!=b[i+3]){i++;continue;}
        int size=b[i+1]+256*(b[i+2]&3);
        if(size<13){i++;continue;}
        if(i+size>n)break;
        if(legacy(b+i,size)){old=YES;i+=size;continue;}
        if(crc(b+i,size,0x3692,0x8408)){i++;continue;}
        NSDictionary *cells=frame(b+i,size,models,identities);
        if(cells){
            // A transmitter can leave and another can occupy the same slot
            // during one read. Require fresh metadata after a reported absence.
            for(NSNumber *unit in models.allKeys){
                if(!cells[unit]){
                    [models removeObjectForKey:unit];
                    [identities removeObjectForKey:unit];
                }
            }
            [results addObject:cells];
        }
        i+=size;
    }
    if(i)[stream replaceBytesInRange:NSMakeRange(0,i) withBytes:NULL length:0];
    return old;
}
static NSDictionary *pack(NSDictionary *cells,NSDictionary *models,NSDictionary *identities) {
    // Never associate an old identity snapshot with a changed set of live slots.
    BOOL matched=identities && [[NSSet setWithArray:models.allKeys] isEqualToSet:[NSSet setWithArray:cells.allKeys]];
    NSMutableArray *tx=[NSMutableArray array];
    for(int j=0;j<4;j++){
        NSNumber *unit=@(1<<j);
        if(!cells[unit])continue;
        int flags=[cells[unit] intValue];
        NSMutableDictionary *row=[@{@"id":@(j+1),@"model":models[unit]?:@"DJI Mic（型号未知）",@"gauge":@((flags>>2)&7),@"charging":@((flags&2)!=0)} mutableCopy];
        if(matched && identities[unit] && [models[unit] isEqual:@"DJI Mic Mini 2"])
            [row addEntriesFromDictionary:identities[unit]];
        [tx addObject:row];
    }
    NSMutableDictionary *reading=[@{@"state":tx.count?@"ok":@"unlinked",@"tx":tx} mutableCopy];
    if(identities[@0])reading[@"receiver"]=identities[@0];
    return reading;
}
static NSDictionary *samplePipe(IOUSBHostPipe *pipe, BOOL showIdentity){
    NSMutableDictionary *identities=showIdentity ? [NSMutableDictionary dictionary] : nil;
    NSMutableData *data=[NSMutableData dataWithLength:1024], *stream=[NSMutableData data];
    NSMutableDictionary *models=[NSMutableDictionary dictionary];
    NSMutableArray *results=[NSMutableArray array];
    BOOL sawLegacy=NO;
    int total=0;NSError *error=nil;
    NSTimeInterval start=NSProcessInfo.processInfo.systemUptime;
    while(NSProcessInfo.processInfo.systemUptime-start<3.6){
        NSUInteger n=0;
        if(![pipe sendIORequestWithData:data bytesTransferred:&n completionTimeout:0.55 error:&error]){
            if(error.code==(int)kIOReturnTimeout)continue;
            break;
        }
        if(!n)continue;
        total++;
        [stream appendBytes:data.bytes length:n];
        if(ingest(stream,models,results,identities))sawLegacy=YES;
        if(results.count>=2 && [results.lastObject isEqual:results[results.count-2]] &&
           [[NSSet setWithArray:models.allKeys] isEqualToSet:[NSSet setWithArray:[results.lastObject allKeys]]] && NSProcessInfo.processInfo.systemUptime-start>1.05)break;
    }
    if(results.count>=2 && [results.lastObject isEqual:results[results.count-2]]){
        return pack(results.lastObject,models,identities);
    }
    if(sawLegacy && !results.count)return @{@"state":@"legacy"};
    return @{@"state":total?@"unknown":@"timeout"};
}
static NSDictionary *readReceiver(BOOL showIdentity){
    int pid=0;io_service_t service=findDevice(&pid);
    if(!service)return @{@"state":@"absent"};
    NSError *err=nil;
    IOUSBHostInterface *dev=[[IOUSBHostInterface alloc] initWithIOService:service options:0 queue:nil error:&err interestHandler:nil];
    IOObjectRelease(service);
    if(!dev)return @{@"state":@"busy"};
    NSDictionary *out=@{@"state":@"unknown"};
    // Mic 3 and Mini 2S: only select alternate 1 on vendor interface 4.
    BOOL selected=NO;
    if(pid!=0x4011 && dev.interfaceDescriptor && dev.interfaceDescriptor->bAlternateSetting==0){
        selected=[dev selectAlternateSetting:1 error:&err];
        if(!selected){[dev destroy];return out;}
    }
    IOUSBHostPipe *pipe=[dev copyPipeWithAddress:pid==0x4011?0x86:0x81 error:&err];
    if(!pipe && pid!=0x4011)pipe=[dev copyPipeWithAddress:0x84 error:&err];
    if(pipe)out=samplePipe(pipe,showIdentity && pid==0x4011);
    if(selected)[dev selectAlternateSetting:0 error:NULL];
    [dev destroy];return out;
}
NSDictionary *MBRead(void){return readReceiver(NO);}
NSDictionary *MBDisplayRead(void){return readReceiver(YES);}
