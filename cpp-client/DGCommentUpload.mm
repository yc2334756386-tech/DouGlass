#import "DGCommentUpload.h"
#import "DGCommon.h"
#import "DGFeedCache.h"
#import <CommonCrypto/CommonDigest.h>
#import <CommonCrypto/CommonHMAC.h>
#include <zlib.h>

namespace {
NSString *Encode(NSString *value) {
    static NSCharacterSet *allowed;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        allowed=[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"];
    });
    return [value stringByAddingPercentEncodingWithAllowedCharacters:allowed];
}
NSData *UTF8(NSString *value) { return [value dataUsingEncoding:NSUTF8StringEncoding]; }
NSString *Hex(const unsigned char *bytes, NSUInteger count) {
    NSMutableString *result=[NSMutableString stringWithCapacity:count*2];
    for(NSUInteger i=0;i<count;++i)[result appendFormat:@"%02x",bytes[i]];
    return result;
}
NSString *Hash(NSData *body) {
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(body.bytes,(CC_LONG)body.length,digest);
    return Hex(digest,sizeof digest);
}
NSData *Sign(NSData *key,NSString *text) {
    NSData *value=UTF8(text);
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CCHmac(kCCHmacAlgSHA256,key.bytes,key.length,value.bytes,value.length,digest);
    return [NSData dataWithBytes:digest length:sizeof digest];
}
NSMutableURLRequest *Gateway(NSString *method,NSDictionary *parameters,NSData *body,NSDictionary *auth) {
    NSMutableDictionary *query=[parameters mutableCopy];
    query[@"Version"]=@"2018-08-01";query[@"ServiceId"]=auth[@"service"];
    NSMutableArray *parts=[NSMutableArray array];
    for(NSString *key in [[query allKeys] sortedArrayUsingSelector:@selector(compare:)])
        [parts addObject:[NSString stringWithFormat:@"%@=%@",Encode(key),Encode(query[key])]];
    NSString *encoded=[parts componentsJoinedByString:@"&"];
    NSTimeInterval server=[auth[@"time"] doubleValue];
    NSDate *date=server>0&&fabs(server-NSDate.date.timeIntervalSince1970)>60?[NSDate dateWithTimeIntervalSince1970:server]:NSDate.date;
    NSDateFormatter *formatter=[NSDateFormatter new];
    formatter.locale=[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone=[NSTimeZone timeZoneForSecondsFromGMT:0];
    formatter.dateFormat=@"yyyyMMdd'T'HHmmss'Z'";
    NSString *stamp=[formatter stringFromDate:date],*day=[stamp substringToIndex:8];
    NSString *hash=Hash(body?:NSData.data);
    NSString *headers=body?@"x-amz-content-sha256;x-amz-date;x-amz-security-token":@"x-amz-date;x-amz-security-token";
    NSString *canonicalHeaders=[NSString stringWithFormat:@"%@x-amz-date:%@\nx-amz-security-token:%@\n",
        body?[NSString stringWithFormat:@"x-amz-content-sha256:%@\n",hash]:@"",stamp,auth[@"token"]];
    NSString *canonical=[NSString stringWithFormat:@"%@\n/\n%@\n%@\n%@\n%@",method,encoded,canonicalHeaders,headers,hash];
    NSString *scope=[day stringByAppendingString:@"/cn-north-1/imagex/aws4_request"];
    NSString *message=[NSString stringWithFormat:@"AWS4-HMAC-SHA256\n%@\n%@\n%@",stamp,scope,Hash(UTF8(canonical))];
    NSData *key=Sign(UTF8([@"AWS4" stringByAppendingString:auth[@"secret"]]),day);
    key=Sign(Sign(Sign(key,@"cn-north-1"),@"imagex"),@"aws4_request");
    NSData *signature=Sign(key,message);
    NSURL *url=[NSURL URLWithString:[@"https://imagex.bytedanceapi.com/?" stringByAppendingString:encoded]];
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod=method;request.HTTPBody=body;request.timeoutInterval=25;
    [request setValue:stamp forHTTPHeaderField:@"X-Amz-Date"];
    [request setValue:auth[@"token"] forHTTPHeaderField:@"X-Amz-Security-Token"];
    if(body){
        [request setValue:hash forHTTPHeaderField:@"X-Amz-Content-Sha256"];
        [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    }
    [request setValue:[NSString stringWithFormat:@"AWS4-HMAC-SHA256 Credential=%@/%@, SignedHeaders=%@, Signature=%@",auth[@"access"],scope,headers,Hex((const unsigned char *)signature.bytes,signature.length)] forHTTPHeaderField:@"Authorization"];
    return request;
}
void Send(NSMutableURLRequest *request, DGResult complete) {
    [request setValue:DGUserAgent() forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"https://www.douyin.com" forHTTPHeaderField:@"Origin"];
    [request setValue:@"https://www.douyin.com/" forHTTPHeaderField:@"Referer"];
    [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data,NSURLResponse *response,NSError *error){
        NSInteger status=[response isKindOfClass:NSHTTPURLResponse.class]?[(NSHTTPURLResponse *)response statusCode]:0;
        id value=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;
        if(error||status<200||status>=300||![value isKindOfClass:NSDictionary.class])complete(nil,@"图片上传请求失败");
        else complete(value,nil);
    }] resume];
}
}

void DGUploadCommentImage(DGBridge *bridge,NSData *image,DGResult complete) {
    NSString *uid=DGCurrentFeedScope();
    if([uid isEqualToString:@"anonymous"]){complete(nil,@"请先登录抖音");return;}
    if(!image.length||image.length>10*1024*1024){complete(nil,@"图片大小需在 10 MB 以内");return;}
    CGImageSourceRef source=CGImageSourceCreateWithData((__bridge CFDataRef)image,nullptr);
    NSDictionary *properties=source?CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source,0,nullptr)):nil;
    if(source)CFRelease(source);
    NSNumber *width=properties[(__bridge NSString *)kCGImagePropertyPixelWidth],*height=properties[(__bridge NSString *)kCGImagePropertyPixelHeight];
    if(width.integerValue<1||height.integerValue<1){complete(nil,@"无法读取图片尺寸");return;}
    DGResult finish=^(NSDictionary *result,NSString *error){dispatch_async(dispatch_get_main_queue(),^{complete(result,error);});};
    [bridge request:@"commentUploadAuth" parameters:@{} completion:^(NSDictionary *auth,NSString *error){
        if(error||!auth){finish(nil,error?:@"抖音未返回上传凭证");return;}
        Send(Gateway(@"GET",@{@"Action":@"ApplyImageUpload",@"NeedFallback":@"true",@"FileSize":@(image.length).stringValue,@"s":NSUUID.UUID.UUIDString},nil,auth),^(NSDictionary *response,NSString *error){
            NSDictionary *address=response[@"Result"][@"UploadAddress"],*store=Array(address[@"StoreInfos"]).firstObject;
            NSString *host=Text(String(Array(address[@"UploadHosts"]).firstObject)),*uri=Text(String(store[@"StoreUri"]));
            NSString *session=Text(String(address[@"SessionKey"])),*authorization=Text(String(store[@"Auth"]));
            NSURL *url=[NSURL URLWithString:[NSString stringWithFormat:@"https://%@/upload/v1/%@",host,uri]];
            if(error||!url||![url.host isEqualToString:host]||!uri.length||!session.length||!authorization.length){
                finish(nil,error?:@"抖音未返回有效上传地址");return;
            }
            NSMutableURLRequest *upload=[NSMutableURLRequest requestWithURL:url];
            upload.HTTPMethod=@"POST";upload.HTTPBody=image;upload.timeoutInterval=60;
            NSDictionary *headers=address[@"UploadHeader"];
            if([headers isKindOfClass:NSDictionary.class])for(NSString *name in headers)
                if([headers[name] isKindOfClass:NSString.class])[upload setValue:headers[name] forHTTPHeaderField:name];
            [upload setValue:authorization forHTTPHeaderField:@"Authorization"];
            [upload setValue:[NSString stringWithFormat:@"%08lx",crc32(0,(const Bytef *)image.bytes,(uInt)image.length)] forHTTPHeaderField:@"Content-CRC32"];
            [upload setValue:Encode(uid) forHTTPHeaderField:@"X-Storage-U"];
            [upload setValue:@"application/octet-stream" forHTTPHeaderField:@"Content-Type"];
            [upload setValue:@"attachment; filename=\"comment.jpg\"" forHTTPHeaderField:@"Content-Disposition"];
            Send(upload,^(NSDictionary *uploaded,NSString *error){
                if(error||Number(uploaded[@"code"])!=2000){finish(nil,error?:@"图片未上传成功");return;}
                NSData *body=[NSJSONSerialization dataWithJSONObject:@{@"SessionKey":session} options:0 error:nil];
                Send(Gateway(@"POST",@{@"Action":@"CommitImageUpload"},body,auth),^(NSDictionary *committed,NSString *error){
                    NSDictionary *result=committed[@"Result"],*entry=Array(result[@"Results"]).firstObject;
                    NSString *imageURI=Text(String(entry[@"Uri"]?:entry[@"ImageUri"]));
                    if(error||!imageURI.length){finish(nil,error?:@"抖音未确认图片上传");return;}
                    finish(@{@"uri":imageURI,@"width":width,@"height":height,@"format":@"jpeg"},nil);
                });
            });
        });
    }];
}
