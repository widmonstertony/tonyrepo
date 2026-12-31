// SPDX-License-Identifier: GPL-3.0-or-later
// Madeira Converter Exception: see LICENSE-EXCEPTION.md
// Bounded icacls /grant implementation. Unsupported commands fail, and success
// requires the requested ACE to be read back from the filesystem security API.
#include <windows.h>
#include <aclapi.h>
#include <sddl.h>
#include <shellapi.h>
#include <stdio.h>
#include <wchar.h>
#include <stdlib.h>
#define MAX_GRANTS 16
static int token(const WCHAR *s, DWORD *mask, DWORD *flags) {
    struct permission { const WCHAR *name; DWORD mask, flags; };
    static const struct permission permissions[] = {
        {L"OI",0,OBJECT_INHERIT_ACE},{L"CI",0,CONTAINER_INHERIT_ACE},
        {L"IO",0,INHERIT_ONLY_ACE},{L"NP",0,NO_PROPAGATE_INHERIT_ACE},
        {L"F",FILE_ALL_ACCESS,0},{L"M",FILE_GENERIC_READ|FILE_GENERIC_WRITE|FILE_GENERIC_EXECUTE|DELETE,0},
        {L"RX",FILE_GENERIC_READ|FILE_GENERIC_EXECUTE,0},{L"R",FILE_GENERIC_READ,0},
        {L"W",FILE_GENERIC_WRITE,0},{L"D",DELETE,0},{L"DE",DELETE,0},
        {L"RC",READ_CONTROL,0},{L"WDAC",WRITE_DAC,0},{L"WO",WRITE_OWNER,0},
        {L"S",SYNCHRONIZE,0},{L"GR",GENERIC_READ,0},{L"GW",GENERIC_WRITE,0},
        {L"GE",GENERIC_EXECUTE,0},{L"GA",GENERIC_ALL,0},{L"RD",FILE_READ_DATA,0},
        {L"WD",FILE_WRITE_DATA,0},{L"AD",FILE_APPEND_DATA,0},
        {L"REA",FILE_READ_EA,0},{L"WEA",FILE_WRITE_EA,0},{L"X",FILE_EXECUTE,0},
        {L"DC",FILE_DELETE_CHILD,0},{L"RA",FILE_READ_ATTRIBUTES,0},{L"WA",FILE_WRITE_ATTRIBUTES,0}
    };
    for (unsigned i=0;i<sizeof(permissions)/sizeof(permissions[0]);i++)
        if (!_wcsicmp(s,permissions[i].name)) { *mask |= permissions[i].mask; *flags |= permissions[i].flags; return 1; }
    return 0;
}
static int permissions(const WCHAR *s, DWORD *mask, DWORD *flags) {
    *mask=*flags=0;
    while (*s) {
        WCHAR part[16]; unsigned n=0;
        if (*s==L'(') {
            s++;
            for (;;) {
                n=0;
                while (*s && *s!=L',' && *s!=L')') {
                    if(n>=15) return 0; part[n++]=*s++;
                }
                part[n]=0; if(!n || !token(part,mask,flags)) return 0;
                if(*s==L',') { s++; continue; }
                if(*s!=L')') return 0; s++; break;
            }
        } else {
            while (*s && *s!=L'(') { if(n>=15) return 0; part[n++]=*s++; }
            part[n]=0; if(!n || !token(part,mask,flags)) return 0;
        }
    }
    return *mask!=0;
}
static DWORD grant_spec(const WCHAR *arg, EXPLICIT_ACCESSW *entry, PSID *sid) {
    const WCHAR *colon=wcschr(arg,L':'); DWORD size,domain_size=0; SID_NAME_USE use;
    WCHAR *name,*domain=NULL;
    if(!colon || colon==arg || colon-arg>256 || wcslen(colon+1)>256) return ERROR_INVALID_PARAMETER;
    name=calloc((size_t)(colon-arg)+1,sizeof(WCHAR)); if(!name) return ERROR_NOT_ENOUGH_MEMORY;
    wmemcpy(name,arg,(size_t)(colon-arg));
    if(!permissions(colon+1,&entry->grfAccessPermissions,&entry->grfInheritance)) { free(name); return ERROR_INVALID_PARAMETER; }
    if(name[0]==L'*') {
        if(!ConvertStringSidToSidW(name+1,sid)) { DWORD e=GetLastError(); free(name); return e; }
    } else {
        size=0; LookupAccountNameW(NULL,name,NULL,&size,NULL,&domain_size,&use);
        if(!size || GetLastError()!=ERROR_INSUFFICIENT_BUFFER) { DWORD e=GetLastError(); free(name); return e?e:ERROR_NONE_MAPPED; }
        *sid=LocalAlloc(LMEM_FIXED,size); domain=calloc(domain_size?domain_size:1,sizeof(WCHAR));
        if(!*sid || !domain) { LocalFree(*sid); *sid=NULL; free(domain); free(name); return ERROR_NOT_ENOUGH_MEMORY; }
        if(!LookupAccountNameW(NULL,name,*sid,&size,domain,&domain_size,&use)) { DWORD e=GetLastError(); LocalFree(*sid); *sid=NULL; free(domain); free(name); return e; }
        free(domain);
    }
    free(name); entry->grfAccessMode=GRANT_ACCESS;
    BuildTrusteeWithSidW(&entry->Trustee,*sid); return ERROR_SUCCESS;
}
static int contains_grant(PACL acl, const EXPLICIT_ACCESSW *wanted, PSID sid) {
    DWORD mask=0; int inherited_flags=0;
    if(!acl) return 0; // The newly requested inheritable ACE must persist.
    for(WORD i=0;i<acl->AceCount;i++) {
        ACCESS_ALLOWED_ACE *ace=NULL;
        if(!GetAce(acl,i,(void **)&ace)) return 0;
        if(ace->Header.AceType==ACCESS_ALLOWED_ACE_TYPE && EqualSid(&ace->SidStart,sid)) {
            if((ace->Header.AceFlags & wanted->grfInheritance)==wanted->grfInheritance) {
                mask |= ace->Mask; inherited_flags=1;
            }
        }
    }
    if((mask & wanted->grfAccessPermissions)!=wanted->grfAccessPermissions || !inherited_flags)
        fprintf(stderr,"[acl] readback ACEs=%u matching-mask=%lx expected-mask=%lx expected-inheritance=%lx flags-match=%d\n",
                acl->AceCount,mask,wanted->grfAccessPermissions,wanted->grfInheritance,inherited_flags);
    return (mask & wanted->grfAccessPermissions)==wanted->grfAccessPermissions && inherited_flags;
}
static DWORD apply(const WCHAR *path, ULONG count, EXPLICIT_ACCESSW *entries, PSID *sids) {
    PSECURITY_DESCRIPTOR old_sd=NULL,new_sd=NULL; PACL old_acl=NULL,new_acl=NULL,check=NULL;
    DWORD e=GetNamedSecurityInfoW((WCHAR *)path,SE_FILE_OBJECT,DACL_SECURITY_INFORMATION,NULL,NULL,&old_acl,NULL,&old_sd);
    if(e) return e;
    e=SetEntriesInAclW(count,entries,old_acl,&new_acl);
    if(!e) e=SetNamedSecurityInfoW((WCHAR *)path,SE_FILE_OBJECT,DACL_SECURITY_INFORMATION,NULL,NULL,new_acl,NULL);
    if(!e) {
        e=GetNamedSecurityInfoW((WCHAR *)path,SE_FILE_OBJECT,DACL_SECURITY_INFORMATION,NULL,NULL,&check,NULL,&new_sd);
        if(!e) for(ULONG i=0;i<count;i++) if(!contains_grant(check,&entries[i],sids[i])) { e=ERROR_INVALID_DATA; break; }
        if(e) {
            DWORD rollback=SetNamedSecurityInfoW((WCHAR *)path,SE_FILE_OBJECT,DACL_SECURITY_INFORMATION,NULL,NULL,old_acl,NULL);
            if(rollback) fprintf(stderr,"[acl] rollback failed code=%lu\n",rollback);
        }
    }
    LocalFree(old_sd); LocalFree(new_sd); LocalFree(new_acl); return e;
}
#ifndef MADEIRA_ACL_NO_MAIN
int __cdecl main(void) {
    int argc=0,quiet=0,grant=0; ULONG count=0; DWORD e=0;
    WCHAR **argv=CommandLineToArgvW(GetCommandLineW(),&argc);
    EXPLICIT_ACCESSW entries[MAX_GRANTS]={0}; PSID sids[MAX_GRANTS]={0};
    if(!argv) return (int)GetLastError();
    if(argc<4 || wcslen(argv[1])>32767 || wcspbrk(argv[1],L"*?")) { e=ERROR_INVALID_PARAMETER; goto done; }
    for(int i=2;i<argc;i++) {
        if(!_wcsicmp(argv[i],L"/q")) quiet=1;
        else if(!_wcsicmp(argv[i],L"/grant")) grant=1;
        else if(argv[i][0]==L'/' || !grant || count==MAX_GRANTS) { e=ERROR_INVALID_PARAMETER; goto done; }
        else { e=grant_spec(argv[i],&entries[count],&sids[count]); if(e) goto done; count++; }
    }
    if(!count) { e=ERROR_INVALID_PARAMETER; goto done; }
    e=apply(argv[1],count,entries,sids);
done:
    if(e || !quiet) fprintf(stderr,"[acl] grants=%lu result=%lu verified=%d\n",count,e,e==0);
    for(ULONG i=0;i<MAX_GRANTS;i++) LocalFree(sids[i]); LocalFree(argv); return (int)e;
}
#endif
