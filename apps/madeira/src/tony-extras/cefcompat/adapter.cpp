#include <atomic>
#include <cstring>
#include <windows.h>
#include "include/cef_api_hash.h"
#include "include/capi/cef_app_capi.h"
#include "libcef_dll/cpptoc/render_process_handler_cpptoc.h"
#include "CefWing/App/CefViewRenderApp.h"
void log_debug(const char*,...) {}
void log_info(const char*,...) {}
void log_error(const char*,...) {}
void log_fatal(const char*,...) {}
static void note(const char *s) {
    DWORD n=0;
    WriteFile(GetStdHandle(STD_ERROR_HANDLE),s,(DWORD)strlen(s),&n,nullptr);
}
// Preserve the host's browser callbacks. CEF owns the incoming app reference.
// Only the matching SDK and a missing renderer can use the local implementation.
struct Combined {
    cef_app_t api{};
    std::atomic<unsigned> refs{1};
    cef_app_t *host;
    CefRefPtr<CefRenderProcessHandler> view;
    static Combined *get(void *p){return static_cast<Combined*>(p);}
    explicit Combined(cef_app_t *a):host(a) {
        api.base.size=sizeof(api);
        api.base.add_ref=[](cef_base_ref_counted_t *p){ ++get(p)->refs; };
        api.base.release=[](cef_base_ref_counted_t *p)->int {
            auto self=get(p);
            if (--self->refs) return 0;
            self->host->base.release(&self->host->base);
            delete self;
            return 1;
        };
        api.base.has_one_ref=[](cef_base_ref_counted_t *p)->int { return get(p)->refs==1; };
        api.base.has_at_least_one_ref=[](cef_base_ref_counted_t *p)->int { return get(p)->refs!=0; };
        if(a->on_before_command_line_processing) api.on_before_command_line_processing=[](cef_app_t *p,const cef_string_t *t,cef_command_line_t *c) {
            auto h=get(p)->host; h->on_before_command_line_processing(h,t,c);
        };
        if(a->on_register_custom_schemes) api.on_register_custom_schemes=[](cef_app_t *p,cef_scheme_registrar_t *r) {
            auto h=get(p)->host; h->on_register_custom_schemes(h,r);
        };
        if(a->get_resource_bundle_handler) api.get_resource_bundle_handler=[](cef_app_t *p) {
            auto h=get(p)->host; return h->get_resource_bundle_handler(h);
        };
        if(a->get_browser_process_handler) api.get_browser_process_handler=[](cef_app_t *p) {
            auto h=get(p)->host; return h->get_browser_process_handler(h);
        };
        api.get_render_process_handler=[](cef_app_t *p)->cef_render_process_handler_t* {
            auto self=get(p); auto h=self->host;
            if(h->get_render_process_handler) {
                auto r=h->get_render_process_handler(h);
                if(r)return r;
            }
            if(!self->view) {
                note("[winpad-cef] creating renderer\n");
                self->view=new CefViewRenderApp(CefString(),CefString("CallBridge"));
            }
            return CefRenderProcessHandlerCppToC::Wrap(self->view);
        };
    }
};
extern "C" int WinPadInitialize(const cef_main_args_t *args, const cef_settings_t *settings, cef_app_t *app, void *sandbox) {
    const char *abi=cef_api_hash(0);
    if (abi && !strcmp(abi,CEF_API_HASH_PLATFORM) && app && app->base.size==sizeof(cef_app_t) &&
        app->base.release && settings && settings->size==sizeof(cef_settings_t) && wcsstr(GetCommandLineW(), L"--single-process")) {
        note("[winpad-cef] matching CEF 102 client\n");
        app=&(new Combined(app))->api;
    } else note("[winpad-cef] default client\n");
    return cef_initialize(args,settings,app,sandbox);
}
