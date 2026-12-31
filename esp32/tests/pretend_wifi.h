// Made-up Wi-Fi, for the tests and for QEMU. "Home" takes the password "correct horse".
#pragma once
#include <string>
#include <vector>

#include "network.h"

namespace softkey::pretend {

inline std::vector<WifiPlace> places() {
    return {{"Neighbour <b>5G</b>", -75, true, ""}, {"Home", -70, true, ""}, {"Home", -48, true, ""}, {"Café", -65, false, ""},
            {"Office", -55, true, "It wants a user name as well,\nwhich Softkey can't give it"}, {"Attic", -88, true, ""}, {"A network with a name of 32 bits", -79, true, ""}};
}

/// Empty if it would join
inline std::string why_not(const std::string &name, const std::string &password) {
    if (name == "Home") return password == "correct horse" ? "" : "That password didn't work";
    if (name == "Hidden") return password == "~`|\\ aZ9" ? "" : "That password didn't work";
    if (name == "Café") return password.empty() ? "" : "It has no password";
    return "It couldn't be found. Is it in range?";
}

}  // namespace softkey::pretend
