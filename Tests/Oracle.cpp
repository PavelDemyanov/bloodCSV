#include "Table.hpp"
#include <iostream>
using namespace pk;
int main(int argc, char **argv) {
    for (int file = 1; file < argc; ++file) {
        try {
            string path = argv[file];
            Table doc(load(path));
            save(doc, path + ".same");
            doc.put(doc.height() - 1, 1, doc.cell(doc.height() - 1, 1) + "; \"42\"\r\nline");
            save(doc, path + ".changed");
            std::cout << path << "\t" << doc.height() << "\t" << doc.width() << "\t" << int(doc.output.separator)
                      << "\t" << int(doc.output.quote) << "\t" << name(doc.output.encoding) << "\n";
        } catch (const std::exception& e) {
            std::cout << argv[file] << "\tERROR\t" << e.what() << "\n";
        }
    }
}
