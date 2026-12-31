#pragma once
#include <string>
#include <string_view>

namespace wallpaper {
// MSL cannot bind an inout thread float& to a component of a vector.
// Copy in/out on the generated assignment only. Do not modify the user's
// shader files, function prototypes, return expressions, or other calls.
inline std::string WMParticleSource(const std::string& source) {
    constexpr std::string_view name = "ComputeParticleProjectedPosition";
    constexpr std::string_view argument = ", v.v_TexCoord.z,";
    std::string output;
    size_t start = 0, serial = 0;
    for (size_t line = 0; line < source.size();) {
        size_t end = source.find('\n', line);
        if (end == std::string::npos) end = source.size();
        std::string_view text(source.data()+line, end-line);
        const auto call = text.find(name);
        auto arg = text.find(argument);
        auto indent = text.find_first_not_of(" \t");
        if (call != text.npos && arg != text.npos && indent != text.npos &&
            text.substr(indent, 2) != "//" && text.find(" = ") < call &&
            call < arg && text.find(");", arg) != text.npos &&
            text.find(';') == text.find_last_of(';')) {
            std::string pad(text.substr(0,indent));
            std::string id = "wmNearFadeTmp" + std::to_string(serial++);
            output.append(source,start,line-start);
            output += pad + "float " + id + " = v.v_TexCoord.z;\n";
            output += text.substr(0,arg);
            output += ", " + id + ",";
            output += text.substr(arg+argument.size());
            output += "\n" + pad + "v.v_TexCoord.z = " + id + ";";
            start = end;
        }
        line=end+1;
    }
    output.append(source,start);
    return output;
}
}
