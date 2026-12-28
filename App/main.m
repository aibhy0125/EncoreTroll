// EncoreTroll: convert a decrypted iOS 17/18 IPA into one that runs on this
// iOS 16 device, entirely on-device and without a jailbreak. The heavy lifting
// is Encore-Lite's patcher (see ../Patcher, GPL-3.0), bundled as the
// `encore-helper` executable and run as root through TrollStore's persona
// mechanism (the same spawnRoot approach TrollStore's own TSUtil uses).
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <errno.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#define POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE 1
extern int posix_spawnattr_set_persona_np(const posix_spawnattr_t *restrict, uid_t, uint32_t);
extern int posix_spawnattr_set_persona_uid_np(const posix_spawnattr_t *restrict, uid_t);
extern int posix_spawnattr_set_persona_gid_np(const posix_spawnattr_t *restrict, uid_t);
extern char **environ;

// Runs `path` as root (persona 99, uid/gid 0), merging stdout+stderr into
// `onLine` callbacks. Falls back to a plain spawn if the persona spawn is
// refused. Returns the exit status, or -1 if it could not start at all.
static int spawnHelper(NSString *path, NSArray<NSString *> *args, NSDictionary<NSString *, NSString *> *extraEnv,
                       void (^onLine)(NSString *)) {
    for (int attempt = 0; attempt < 2; attempt++) {
        int pipefd[2];
        if (pipe(pipefd)) return -1;
        posix_spawn_file_actions_t actions;
        posix_spawn_file_actions_init(&actions);
        posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDOUT_FILENO);
        posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDERR_FILENO);
        posix_spawn_file_actions_addclose(&actions, pipefd[0]);
        posix_spawn_file_actions_addclose(&actions, pipefd[1]);

        posix_spawnattr_t attr;
        posix_spawnattr_init(&attr);
        if (attempt == 0) {
            posix_spawnattr_set_persona_np(&attr, 99, POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE);
            posix_spawnattr_set_persona_uid_np(&attr, 0);
            posix_spawnattr_set_persona_gid_np(&attr, 0);
        }

        NSMutableArray<NSString *> *argv = [NSMutableArray arrayWithObject:path.lastPathComponent];
        [argv addObjectsFromArray:args];
        char **argvC = calloc(argv.count + 1, sizeof(char *));
        for (NSUInteger i = 0; i < argv.count; i++) argvC[i] = strdup(argv[i].UTF8String);

        NSMutableArray<NSString *> *env = [NSMutableArray array];
        for (char **e = environ; *e; e++) [env addObject:@(*e)];
        for (NSString *key in extraEnv) [env addObject:[NSString stringWithFormat:@"%@=%@", key, extraEnv[key]]];
        char **envC = calloc(env.count + 1, sizeof(char *));
        for (NSUInteger i = 0; i < env.count; i++) envC[i] = strdup(env[i].UTF8String);

        pid_t pid = 0;
        int spawnError = posix_spawn(&pid, path.UTF8String, &actions, &attr, argvC, envC);
        posix_spawn_file_actions_destroy(&actions);
        posix_spawnattr_destroy(&attr);
        for (NSUInteger i = 0; i < argv.count; i++) free(argvC[i]);
        free(argvC);
        for (NSUInteger i = 0; i < env.count; i++) free(envC[i]);
        free(envC);
        close(pipefd[1]);
        if (spawnError) {
            close(pipefd[0]);
            if (attempt == 0) { onLine([NSString stringWithFormat:@"以 root 启动失败（%s），改用普通方式重试…", strerror(spawnError)]); continue; }
            onLine([NSString stringWithFormat:@"无法启动转换程序：%s", strerror(spawnError)]);
            return -1;
        }
        FILE *stream = fdopen(pipefd[0], "r");
        char *line = NULL; size_t cap = 0; ssize_t n;
        while ((n = getline(&line, &cap, stream)) > 0) {
            while (n > 0 && (line[n - 1] == '\n' || line[n - 1] == '\r')) line[--n] = 0;
            if (n > 0) onLine(@(line));
        }
        free(line);
        fclose(stream);
        int status = 0;
        while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
        if (WIFEXITED(status)) return WEXITSTATUS(status);
        onLine([NSString stringWithFormat:@"转换程序被系统终止（信号 %d），可能是内存不足", WTERMSIG(status)]);
        return 128 + WTERMSIG(status);
    }
    return -1;
}

@interface ViewController : UIViewController <UIDocumentPickerDelegate, UIDocumentInteractionControllerDelegate>
@property (nonatomic, strong) UILabel *fileLabel;
@property (nonatomic, strong) UITextView *logView;
@property (nonatomic, strong) UIButton *pickButton, *convertButton, *installButton, *shareButton;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, copy) NSURL *inputURL, *outputURL;
@property (nonatomic, strong) UIDocumentInteractionController *interaction;
@property (nonatomic) BOOL converting;
- (void)handleIncomingURL:(NSURL *)url;
@end

@implementation ViewController

- (UIButton *)button:(NSString *)title action:(SEL)action primary:(BOOL)primary {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    b.layer.cornerRadius = 12;
    b.contentEdgeInsets = UIEdgeInsetsMake(12, 16, 12, 16);
    if (primary) {
        b.backgroundColor = UIColor.systemBlueColor;
        [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    } else {
        b.backgroundColor = UIColor.secondarySystemBackgroundColor;
    }
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Encore 转换";
    self.view.backgroundColor = UIColor.systemBackgroundColor;

    UILabel *intro = [UILabel new];
    intro.numberOfLines = 0;
    intro.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    intro.text = @"把已解密、要求 iOS 17/18 的 IPA 转换成本机 iOS 能运行的版本，全程在手机上完成，不需要越狱。\n\n注意：输入必须是已解密的 IPA；要求 iOS 26 的 App 无法转换；转换后的 App 没有越狱 Hook 修复，个别功能可能不完整。";

    self.fileLabel = [UILabel new];
    self.fileLabel.numberOfLines = 0;
    self.fileLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    self.fileLabel.textColor = UIColor.secondaryLabelColor;
    self.fileLabel.text = @"尚未选择 IPA（也可以从文件 App 或其他应用把 IPA 分享到这里）";

    self.pickButton = [self button:@"选择 IPA 文件" action:@selector(pick) primary:NO];
    self.convertButton = [self button:@"开始转换" action:@selector(convert) primary:YES];
    self.convertButton.enabled = NO;
    self.convertButton.alpha = 0.4;
    self.installButton = [self button:@"用巨魔安装" action:@selector(install) primary:NO];
    self.shareButton = [self button:@"分享 / 保存转换结果" action:@selector(share) primary:NO];
    self.installButton.hidden = self.shareButton.hidden = YES;

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.spinner.hidesWhenStopped = YES;

    self.logView = [UITextView new];
    self.logView.editable = NO;
    self.logView.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];
    self.logView.backgroundColor = UIColor.secondarySystemBackgroundColor;
    self.logView.layer.cornerRadius = 12;
    self.logView.text = @"日志会显示在这里。\n";

    UIStackView *buttons = [[UIStackView alloc] initWithArrangedSubviews:@[self.pickButton, self.convertButton, self.installButton, self.shareButton]];
    buttons.axis = UILayoutConstraintAxisVertical;
    buttons.spacing = 10;

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[intro, self.fileLabel, buttons, self.spinner, self.logView]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 14;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:safe.topAnchor constant:16],
        [stack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [stack.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-16],
        [self.logView.heightAnchor constraintGreaterThanOrEqualToConstant:160],
    ]];
}

- (void)log:(NSString *)line {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.logView.text = [self.logView.text stringByAppendingFormat:@"%@\n", line];
        [self.logView scrollRangeToVisible:NSMakeRange(self.logView.text.length, 0)];
    });
}

- (void)setInput:(NSURL *)url {
    [self loadViewIfNeeded];
    self.inputURL = url;
    self.outputURL = nil;
    self.installButton.hidden = self.shareButton.hidden = YES;
    unsigned long long size = [NSFileManager.defaultManager attributesOfItemAtPath:url.path error:nil].fileSize;
    self.fileLabel.text = [NSString stringWithFormat:@"已选择：%@（%.1f MB）", url.lastPathComponent, size / 1048576.0];
    self.convertButton.enabled = !self.converting;
    self.convertButton.alpha = self.converting ? 0.4 : 1;
    [self log:[NSString stringWithFormat:@"已选择 %@", url.lastPathComponent]];
}

- (void)handleIncomingURL:(NSURL *)url {
    if (![url.pathExtension.lowercaseString isEqual:@"ipa"]) {
        [self log:@"收到的文件不是 IPA，已忽略"];
        return;
    }
    // Copy into our container so the root helper can read it regardless of
    // where it came from.
    NSURL *docs = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *inbox = [docs URLByAppendingPathComponent:@"Inbox" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:inbox withIntermediateDirectories:YES attributes:nil error:nil];
    NSURL *copy = [inbox URLByAppendingPathComponent:url.lastPathComponent];
    BOOL scoped = [url startAccessingSecurityScopedResource];
    [NSFileManager.defaultManager removeItemAtURL:copy error:nil];
    NSError *error = nil;
    BOOL ok = [NSFileManager.defaultManager copyItemAtURL:url toURL:copy error:&error];
    if (scoped) [url stopAccessingSecurityScopedResource];
    if (!ok) { [self log:[NSString stringWithFormat:@"复制文件失败：%@", error.localizedDescription]]; return; }
    [self setInput:copy];
}

- (void)pick {
    NSMutableArray<UTType *> *types = [NSMutableArray array];
    UTType *ipa = [UTType typeWithIdentifier:@"com.apple.itunes.ipa"];
    if (ipa) [types addObject:ipa];
    [types addObject:UTTypeData];
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (urls.firstObject) [self handleIncomingURL:urls.firstObject];
}

- (void)convert {
    if (!self.inputURL || self.converting) return;
    self.converting = YES;
    self.convertButton.enabled = NO;
    self.convertButton.alpha = 0.4;
    self.pickButton.enabled = NO;
    self.installButton.hidden = self.shareButton.hidden = YES;
    [self.spinner startAnimating];
    UIApplication.sharedApplication.idleTimerDisabled = YES;

    NSURL *docs = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *outDir = [docs URLByAppendingPathComponent:@"Converted" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:outDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *base = [self.inputURL.lastPathComponent stringByDeletingPathExtension];
    NSURL *output = [outDir URLByAppendingPathComponent:[NSString stringWithFormat:@"%@-Encore.ipa", base]];
    NSString *work = [NSTemporaryDirectory() stringByAppendingPathComponent:@"encore-troll"];
    [NSFileManager.defaultManager createDirectoryAtPath:work withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *helper = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"encore-helper"];
    NSURL *input = self.inputURL;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        int status = spawnHelper(helper, @[@"convert", input.path, output.path],
                                 @{@"ENCORE_TROLL_WORK": work},
                                 ^(NSString *line) { [self log:line]; });
        dispatch_async(dispatch_get_main_queue(), ^{
            self.converting = NO;
            self.pickButton.enabled = YES;
            self.convertButton.enabled = YES;
            self.convertButton.alpha = 1;
            [self.spinner stopAnimating];
            UIApplication.sharedApplication.idleTimerDisabled = NO;
            if (status == 0 && [NSFileManager.defaultManager fileExistsAtPath:output.path]) {
                self.outputURL = output;
                self.installButton.hidden = self.shareButton.hidden = NO;
                [self log:@"完成。点“用巨魔安装”，在弹出的列表里选择 TrollStore。"];
            } else {
                [self log:[NSString stringWithFormat:@"转换失败（退出码 %d）。请看上面的日志。", status]];
            }
        });
    });
}

- (void)install {
    if (!self.outputURL) return;
    self.interaction = [UIDocumentInteractionController interactionControllerWithURL:self.outputURL];
    self.interaction.delegate = self;
    self.interaction.UTI = @"com.apple.itunes.ipa";
    if (![self.interaction presentOpenInMenuFromRect:self.installButton.frame inView:self.view animated:YES])
        [self log:@"没有找到能打开 IPA 的应用，请确认巨魔已安装；也可以先分享/保存文件再手动用巨魔打开。"];
}

- (void)share {
    if (!self.outputURL) return;
    UIActivityViewController *sheet = [[UIActivityViewController alloc] initWithActivityItems:@[self.outputURL] applicationActivities:nil];
    sheet.popoverPresentationController.sourceView = self.shareButton;
    sheet.popoverPresentationController.sourceRect = self.shareButton.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

@end

@interface SceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) ViewController *root;
@end

@implementation SceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    UIWindowScene *windowScene = (UIWindowScene *)scene;
    self.window = [[UIWindow alloc] initWithWindowScene:windowScene];
    self.root = [ViewController new];
    self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:self.root];
    [self.window makeKeyAndVisible];
    for (UIOpenURLContext *context in options.URLContexts)
        if (context.URL.isFileURL) [self.root handleIncomingURL:context.URL];
}
- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)contexts {
    for (UIOpenURLContext *context in contexts)
        if (context.URL.isFileURL) [self.root handleIncomingURL:context.URL];
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@end

@implementation AppDelegate
- (UISceneConfiguration *)application:(UIApplication *)application configurationForConnectingSceneSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    UISceneConfiguration *config = [[UISceneConfiguration alloc] initWithName:@"Default" sessionRole:session.role];
    config.delegateClass = SceneDelegate.class;
    return config;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class));
    }
}
