#pragma once
#include "ui/Layout.h"
#include <functional>

namespace qg::test {

void requireLayoutTextFit(const std::function<float(const Item&)>& measureWidth);

} // namespace qg::test
