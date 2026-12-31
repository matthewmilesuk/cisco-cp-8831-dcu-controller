// Reads lines of JSON, {"page":…,"keys":[…],"note":"…"}, and writes the picture of each. Used by test_pages.py.
#include <iostream>

#include "pages.h"

int main() {
    std::string line;
    while (std::getline(std::cin, line)) {
        auto json = softkey::Json::parse(line);
        if (!json) return 1;
        std::vector<std::string> keys;
        for (auto &key : (*json)["keys"].items()) keys.push_back(softkey::line_of(key));
        softkey::Bitmap bitmap;
        softkey::draw(bitmap, (*json)["page"], keys, (*json)["note"].text());
        std::cout.write(reinterpret_cast<const char *>(bitmap.bytes.data()), bitmap.bytes.size());
    }
}
