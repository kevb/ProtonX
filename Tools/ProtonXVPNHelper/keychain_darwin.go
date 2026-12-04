// Copyright (c) 2026 ProtonX contributors. SPDX-License-Identifier: GPL-3.0-or-later
package main

/*
#cgo LDFLAGS: -framework Security -framework CoreFoundation
#include <Security/Security.h>
#include <CoreFoundation/CoreFoundation.h>
#include <stdlib.h>
#include <string.h>
static CFMutableDictionaryRef px_vpn_query(void) {
 CFMutableDictionaryRef q=CFDictionaryCreateMutable(NULL,0,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
 CFDictionarySetValue(q,kSecClass,kSecClassGenericPassword);
 CFDictionarySetValue(q,kSecAttrService,CFSTR("org.kevb.ProtonX.VPN.Native"));
 CFDictionarySetValue(q,kSecAttrAccount,CFSTR("session"));
 CFDictionarySetValue(q,kSecAttrSynchronizable,kCFBooleanFalse);
 return q;
}
static int px_vpn_read(void **bytes, long *size) {
 CFMutableDictionaryRef q=px_vpn_query();CFDictionarySetValue(q,kSecReturnData,kCFBooleanTrue);CFDictionarySetValue(q,kSecMatchLimit,kSecMatchLimitOne);
 CFTypeRef result=NULL;OSStatus status=SecItemCopyMatching(q,&result);CFRelease(q);
 if(status!=errSecSuccess) return status;
 if(!result || CFGetTypeID(result)!=CFDataGetTypeID()) { if(result) CFRelease(result);return errSecDecode; }
 CFDataRef data=(CFDataRef)result;*size=CFDataGetLength(data);
 if(*size<=0 || *size>32768) { CFRelease(result);return errSecDecode; }
 *bytes=malloc(*size);if(!*bytes) { CFRelease(result);return errSecAllocate; }
 memcpy(*bytes,CFDataGetBytePtr(data),*size);CFRelease(result);return 0;
}
static int px_vpn_write(const void *bytes,long size) {
 CFMutableDictionaryRef q=px_vpn_query();CFDataRef data=CFDataCreate(NULL,bytes,size);
 CFMutableDictionaryRef a=CFDictionaryCreateMutable(NULL,0,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
 CFDictionarySetValue(a,kSecValueData,data);OSStatus status=SecItemUpdate(q,a);
 if(status==errSecItemNotFound) {
  CFDictionarySetValue(q,kSecValueData,data);CFDictionarySetValue(q,kSecAttrAccessible,kSecAttrAccessibleWhenUnlockedThisDeviceOnly);status=SecItemAdd(q,NULL);
 }
 CFRelease(a);CFRelease(data);CFRelease(q);return status;
}
static int px_vpn_delete(void) { CFMutableDictionaryRef q=px_vpn_query();OSStatus s=SecItemDelete(q);CFRelease(q);return s==errSecItemNotFound ? 0:s; }
static void px_vpn_free(void *p,long n) { volatile unsigned char *b=p;while(n-->0) *b++=0;free(p); }
*/
import "C"
import (
	"errors"
	"unsafe"
)

var (
	errNoSession = errors.New("no_session")
	errStorage   = errors.New("storage_unavailable")
)

type sessionBackend interface {
	Read() ([]byte, error)
	Write([]byte) error
	Delete() error
}

type keychainBackend struct{}

func (keychainBackend) Read() ([]byte, error) {
	var p unsafe.Pointer
	var n C.long
	s := C.px_vpn_read(&p, &n)
	if s == -25300 {
		return nil, errNoSession
	}
	if s != 0 {
		return nil, errStorage
	}
	defer C.px_vpn_free(p, n)
	return C.GoBytes(p, C.int(n)), nil
}

func (keychainBackend) Write(b []byte) error {
	if len(b) == 0 || len(b) > 32768 {
		return errStorage
	}
	if C.px_vpn_write(unsafe.Pointer(&b[0]), C.long(len(b))) != 0 {
		return errStorage
	}
	return nil
}

func (keychainBackend) Delete() error {
	if C.px_vpn_delete() != 0 {
		return errStorage
	}
	return nil
}
