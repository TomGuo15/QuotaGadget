#pragma once
#include "core/Scheduler.h"
#include "providers/AppUpdater.h"
#include <variant>

namespace qg {

struct FetchResult {
    AccountSpec account;
    std::wstring home;
    bool manual = false;
    bool repeatManual = false;
    AccountQuota quota;
};

struct AddAccountResult {
    AccountSpec account;
    std::wstring home;
    bool tryDefault = false;
    std::vector<std::pair<AccountSpec, std::string>> existing;
    bool success = false;
    bool cancelled = false;
    std::string error;
};

struct ConsumeResetTask {
    AccountSpec account;
    std::wstring home;
    std::string expectedAccountId;
    std::string error = "Could not use saved reset.";
};

struct DiscoverResult {
    std::vector<AccountSpec> found;
};

struct CliUpdateTaskResult {
    cliUpdate::Targets targets;
    bool checkApp = false;
    appUpdate::Result app = appUpdate::Result::Failed;
    bool fullPass = false;
    bool success = false;
    cliUpdate::CliUpdateSummary summary;
};

using WorkerResult = std::variant<FetchResult, AddAccountResult, DiscoverResult, CliUpdateTaskResult, ConsumeResetTask>;

void executeWorkerTask(WorkerResult&, CancelToken);
bool mergeRefresh(WorkerResult&, const AccountSpec&, bool manual);

} // namespace qg
