#include "origin.h"
#include <cassert>
int main(){
 assert(permitted_store("https://fever.163.com/store"));
 assert(permitted_store("https://sky.163.com/"));
 assert(permitted_store("https://loadingbaycn.webapp.163.com/games"));
 for (auto x:{"http://fever.163.com/","https://fever.163.com.example.com/","https://sky.163.com@external.example/","https://example.com/","data:","file:///test",""}) assert(!permitted_store(x));
}
