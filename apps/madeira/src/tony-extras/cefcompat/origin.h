#pragma once
#include <string>
static bool permitted_store(const std::string& url) {
  for (const char *prefix : {"https://fever.163.com/","https://loadingbaycn.webapp.163.com/","https://sky.163.com/"})
    if (url.compare(0, std::char_traits<char>::length(prefix),prefix)==0) return true;
  return false;
}
