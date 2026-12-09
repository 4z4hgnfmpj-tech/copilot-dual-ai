#!/usr/bin/env python3
"""生成 ios/CoPilot.xcodeproj：project.pbxproj + 共享 scheme。

用法：
    python3 scripts/gen_xcodeproj.py

工程文件是可再生的：改完 Swift 文件结构后重跑一次即可。
"""
import hashlib
import os
import shutil

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
IOS_DIR = os.path.join(ROOT, "ios")
SOURCE_DIR = os.path.join(IOS_DIR, "CoPilot")
PROJECT_NAME = "CoPilot"
BUNDLE_ID = "com.copilot.dualai"
DEPLOYMENT_TARGET = "16.0"
SWIFT_VERSION = "5.0"


def uid(key):
    return hashlib.sha1(key.encode("utf-8")).hexdigest()[:24].upper()


class Node:
    def __init__(self, name):
        self.name = name
        self.children = {}
        self.files = []


def collect():
    sources, resources, plists = [], [], []
    for dirpath, dirnames, filenames in os.walk(SOURCE_DIR):
        keep = []
        for d in sorted(dirnames):
            if d.startswith("."):
                continue
            if d.endswith(".xcassets"):
                rel_dir = os.path.relpath(dirpath, SOURCE_DIR)
                rel = os.path.normpath(os.path.join(rel_dir, d)) if rel_dir != "." else d
                resources.append(rel)
            else:
                keep.append(d)
        dirnames[:] = keep
        for fn in sorted(filenames):
            if fn.startswith("."):
                continue
            rel_dir = os.path.relpath(dirpath, SOURCE_DIR)
            rel = os.path.normpath(os.path.join(rel_dir, fn)) if rel_dir != "." else fn
            if fn.endswith(".swift"):
                sources.append(rel)
            elif fn.endswith(".plist"):
                plists.append(rel)
            elif fn.endswith(".xcassets"):
                resources.append(rel)
    return sources, resources, plists


def build_tree(paths):
    root = Node(PROJECT_NAME)
    for rel in paths:
        parts = rel.split(os.sep)
        node = root
        for part in parts[:-1]:
            if part not in node.children:
                node.children[part] = Node(part)
            node = node.children[part]
        node.files.append((parts[-1], rel))
    return root


def file_type(rel):
    if rel.endswith(".swift"):
        return "sourcecode.swift"
    if rel.endswith(".plist"):
        return "text.plist.xml"
    if rel.endswith(".xcassets"):
        return "folder.assetcatalog"
    return "text"


PROJECT_SETTINGS_COMMON = """\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;
\t\t\t\tASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS = YES;
\t\t\t\tCLANG_ANALYZER_NONNULL = YES;
\t\t\t\tCLANG_ANALYZER_NUMBER_OBJECT_CONVERSION = YES_AGGRESSIVE;
\t\t\t\tCLANG_ENABLE_MODULES = YES;
\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;
\t\t\t\tCLANG_ENABLE_OBJC_WEAK = YES;
\t\t\t\tCLANG_WARN_BLOCK_CAPTURE_AUTORELEASING = YES;
\t\t\t\tCLANG_WARN_BOOL_CONVERSION = YES;
\t\t\t\tCLANG_WARN_COMMA = YES;
\t\t\t\tCLANG_WARN_CONSTANT_CONVERSION = YES;
\t\t\t\tCLANG_WARN_DEPRECATED_OBJC_IMPLEMENTATIONS = YES;
\t\t\t\tCLANG_WARN_DIRECT_OBJC_ISA_USAGE = YES_ERROR;
\t\t\t\tCLANG_WARN_DOCUMENTATION_COMMENTS = YES;
\t\t\t\tCLANG_WARN_EMPTY_BODY = YES;
\t\t\t\tCLANG_WARN_ENUM_CONVERSION = YES;
\t\t\t\tCLANG_WARN_INFINITE_RECURSION = YES;
\t\t\t\tCLANG_WARN_INT_CONVERSION = YES;
\t\t\t\tCLANG_WARN_NON_LITERAL_NULL_CONVERSION = YES;
\t\t\t\tCLANG_WARN_OBJC_LITERAL_CONVERSION = YES;
\t\t\t\tCLANG_WARN_OBJC_ROOT_CLASS = YES_ERROR;
\t\t\t\tCLANG_WARN_QUOTED_INCLUDE_IN_FRAMEWORK_HEADER = YES;
\t\t\t\tCLANG_WARN_RANGE_LOOP_ANALYSIS = YES;
\t\t\t\tCLANG_WARN_STRICT_PROTOTYPES = YES;
\t\t\t\tCLANG_WARN_SUSPICIOUS_MOVE = YES;
\t\t\t\tCLANG_WARN_UNGUARDED_AVAILABILITY = YES_AGGRESSIVE;
\t\t\t\tCLANG_WARN_UNREACHABLE_CODE = YES;
\t\t\t\tCLANG_WARN__DUPLICATE_METHOD_MATCH = YES;
\t\t\t\tCOPY_PHASE_STRIP = NO;
\t\t\t\tENABLE_STRICT_OBJC_MSGSEND = YES;
\t\t\t\tGCC_C_LANGUAGE_STANDARD = gnu17;
\t\t\t\tGCC_NO_COMMON_BLOCKS = YES;
\t\t\t\tGCC_WARN_64_TO_32_BIT_CONVERSION = YES;
\t\t\t\tGCC_WARN_ABOUT_RETURN_TYPE = YES_ERROR;
\t\t\t\tGCC_WARN_UNDECLARED_SELECTOR = YES;
\t\t\t\tGCC_WARN_UNINITIALIZED_AUTOS = YES_AGGRESSIVE;
\t\t\t\tGCC_WARN_UNUSED_FUNCTION = YES;
\t\t\t\tGCC_WARN_UNUSED_VARIABLE = YES;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = %s;
\t\t\t\tSDKROOT = iphoneos;
\t\t\t\tSWIFT_VERSION = %s;
""" % (DEPLOYMENT_TARGET, SWIFT_VERSION)

DEBUG_ONLY = """\t\t\t\tDEBUG_INFORMATION_FORMAT = dwarf;
\t\t\t\tENABLE_TESTABILITY = YES;
\t\t\t\tGCC_DYNAMIC_NO_PIC = NO;
\t\t\t\tGCC_OPTIMIZATION_LEVEL = 0;
\t\t\t\tGCC_PREPROCESSOR_DEFINITIONS = (
\t\t\t\t\t"DEBUG=1",
\t\t\t\t\t"$(inherited)",
\t\t\t\t);
\t\t\t\tMTL_ENABLE_DEBUG_INFO = INCLUDE_SOURCE;
\t\t\t\tMTL_FAST_MATH = YES;
\t\t\t\tONLY_ACTIVE_ARCH = YES;
\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG $(inherited)";
\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = "-Onone";
"""

RELEASE_ONLY = """\t\t\t\tDEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";
\t\t\t\tENABLE_NS_ASSERTIONS = NO;
\t\t\t\tMTL_ENABLE_DEBUG_INFO = NO;
\t\t\t\tMTL_FAST_MATH = YES;
\t\t\t\tSWIFT_COMPILATION_MODE = wholemodule;
\t\t\t\tVALIDATE_PRODUCT = YES;
"""

TARGET_SETTINGS = """\t\t\t\tASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
\t\t\t\tASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;
\t\t\t\tCODE_SIGN_STYLE = Automatic;
\t\t\t\tCURRENT_PROJECT_VERSION = 1;
\t\t\t\tDEVELOPMENT_TEAM = "";
\t\t\t\tENABLE_PREVIEWS = YES;
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = CoPilot/Info.plist;
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"@executable_path/Frameworks",
\t\t\t\t);
\t\t\t\tMARKETING_VERSION = 1.0;
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = %s;
\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";
\t\t\t\tSUPPORTS_MACCATALYST = NO;
\t\t\t\tSUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD = NO;
\t\t\t\tSWIFT_EMIT_LOC_STRINGS = YES;
\t\t\t\tTARGETED_DEVICE_FAMILY = "1,2";
""" % BUNDLE_ID

SCHEME_TEMPLATE = """<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{TARGET}"
               BuildableName = "{APP}.app"
               BlueprintName = "{APP}"
               ReferencedContainer = "container:{APP}.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES">
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{TARGET}"
            BuildableName = "{APP}.app"
            BlueprintName = "{APP}"
            ReferencedContainer = "container:{APP}.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{TARGET}"
            BuildableName = "{APP}.app"
            BlueprintName = "{APP}"
            ReferencedContainer = "container:{APP}.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""


def generate():
    sources, resources, plists = collect()
    tree = build_tree(sources + resources + plists)

    file_refs = {}
    build_files = {}
    for rel in sources + resources + plists:
        file_refs[rel] = uid("fileref:" + rel)
        build_files[rel] = uid("buildfile:" + rel)

    group_ids = {}

    def walk(node, key):
        group_ids[key] = uid("group:" + key)
        for name, child in sorted(node.children.items()):
            walk(child, key + "/" + name)

    walk(tree, PROJECT_NAME)

    project_id = uid("project")
    main_group_id = uid("group:main")
    products_group_id = uid("group:products")
    target_id = uid("target")
    project_config_list = uid("configlist:project")
    target_config_list = uid("configlist:target")
    sources_phase = uid("phase:sources")
    frameworks_phase = uid("phase:frameworks")
    resources_phase = uid("phase:resources")
    app_ref = uid("fileref:app")

    def group_body(node, key, with_path=True):
        out = []
        for name, child in sorted(node.children.items()):
            out.append(group_body(child, key + "/" + name))
            out.append("")
        out.append("\t\t%s /* %s */ = {" % (group_ids[key], node.name))
        out.append("\t\t\tisa = PBXGroup;")
        out.append("\t\t\tchildren = (")
        for name, child in sorted(node.children.items()):
            out.append("\t\t\t\t%s /* %s */," % (group_ids[key + "/" + name], name))
        for name, rel in sorted(node.files):
            out.append("\t\t\t\t%s /* %s */," % (file_refs[rel], name))
        out.append("\t\t\t);")
        if with_path:
            out.append("\t\t\tpath = %s;" % node.name)
        out.append("\t\t\tsourceTree = \"<group>\";")
        out.append("\t\t};")
        return "\n".join(out)

    L = []
    L.append("// !$*UTF8*$!")
    L.append("{")
    L.append("\tarchiveVersion = 1;")
    L.append("\tclasses = {")
    L.append("\t};")
    L.append("\tobjectVersion = 56;")
    L.append("\tobjects = {")
    L.append("")
    L.append("/* Begin PBXBuildFile section */")
    for rel in sources + resources:
        L.append("\t\t%s /* %s in %s */ = {isa = PBXBuildFile; fileRef = %s /* %s */; };" % (
            build_files[rel], os.path.basename(rel),
            "Sources" if rel in sources else "Resources",
            file_refs[rel], os.path.basename(rel)))
    L.append("/* End PBXBuildFile section */")
    L.append("")
    L.append("/* Begin PBXFileReference section */")
    L.append("\t\t%s /* %s.app */ = {isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = %s.app; sourceTree = BUILT_PRODUCTS_DIR; };" % (app_ref, PROJECT_NAME, PROJECT_NAME))
    for rel in sources + resources + plists:
        L.append("\t\t%s /* %s */ = {isa = PBXFileReference; lastKnownFileType = %s; path = %s; sourceTree = \"<group>\"; };" % (
            file_refs[rel], os.path.basename(rel), file_type(rel), os.path.basename(rel)))
    L.append("/* End PBXFileReference section */")
    L.append("")
    L.append("/* Begin PBXFrameworksBuildPhase section */")
    L.append("\t\t%s /* Frameworks */ = {" % frameworks_phase)
    L.append("\t\t\tisa = PBXFrameworksBuildPhase;")
    L.append("\t\t\tbuildActionMask = 2147483647;")
    L.append("\t\t\tfiles = (")
    L.append("\t\t\t);")
    L.append("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    L.append("\t\t};")
    L.append("/* End PBXFrameworksBuildPhase section */")
    L.append("")
    L.append("/* Begin PBXGroup section */")
    L.append("\t\t%s /* Main Group */ = {" % main_group_id)
    L.append("\t\t\tisa = PBXGroup;")
    L.append("\t\t\tchildren = (")
    L.append("\t\t\t\t%s /* %s */," % (group_ids[PROJECT_NAME], PROJECT_NAME))
    L.append("\t\t\t\t%s /* Products */," % products_group_id)
    L.append("\t\t\t);")
    L.append("\t\t\tsourceTree = \"<group>\";")
    L.append("\t\t};")
    L.append(group_body(tree, PROJECT_NAME))
    L.append("\t\t%s /* Products */ = {" % products_group_id)
    L.append("\t\t\tisa = PBXGroup;")
    L.append("\t\t\tchildren = (")
    L.append("\t\t\t\t%s /* %s.app */," % (app_ref, PROJECT_NAME))
    L.append("\t\t\t);")
    L.append("\t\t\tname = Products;")
    L.append("\t\t\tsourceTree = \"<group>\";")
    L.append("\t\t};")
    L.append("/* End PBXGroup section */")
    L.append("")
    L.append("/* Begin PBXNativeTarget section */")
    L.append("\t\t%s /* %s */ = {" % (target_id, PROJECT_NAME))
    L.append("\t\t\tisa = PBXNativeTarget;")
    L.append("\t\t\tbuildConfigurationList = %s /* Build configuration list for PBXNativeTarget \"%s\" */;" % (target_config_list, PROJECT_NAME))
    L.append("\t\t\tbuildPhases = (")
    L.append("\t\t\t\t%s /* Sources */," % sources_phase)
    L.append("\t\t\t\t%s /* Frameworks */," % frameworks_phase)
    L.append("\t\t\t\t%s /* Resources */," % resources_phase)
    L.append("\t\t\t);")
    L.append("\t\t\tbuildRules = (")
    L.append("\t\t\t);")
    L.append("\t\t\tdependencies = (")
    L.append("\t\t\t);")
    L.append("\t\t\tname = %s;" % PROJECT_NAME)
    L.append("\t\t\tproductName = %s;" % PROJECT_NAME)
    L.append("\t\t\tproductReference = %s /* %s.app */;" % (app_ref, PROJECT_NAME))
    L.append("\t\t\tproductType = \"com.apple.product-type.application\";")
    L.append("\t\t};")
    L.append("/* End PBXNativeTarget section */")
    L.append("")
    L.append("/* Begin PBXProject section */")
    L.append("\t\t%s /* Project object */ = {" % project_id)
    L.append("\t\t\tisa = PBXProject;")
    L.append("\t\t\tattributes = {")
    L.append("\t\t\t\tBuildIndependentTargetsInParallel = 1;")
    L.append("\t\t\t\tLastSwiftUpdateCheck = 1600;")
    L.append("\t\t\t\tLastUpgradeCheck = 1600;")
    L.append("\t\t\t\tTargetAttributes = {")
    L.append("\t\t\t\t\t%s = {" % target_id)
    L.append("\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;")
    L.append("\t\t\t\t\t};")
    L.append("\t\t\t\t};")
    L.append("\t\t\t};")
    L.append("\t\t\tbuildConfigurationList = %s /* Build configuration list for PBXProject \"%s\" */;" % (project_config_list, PROJECT_NAME))
    L.append("\t\t\tcompatibilityVersion = \"Xcode 14.0\";")
    L.append("\t\t\tdevelopmentRegion = en;")
    L.append("\t\t\thasScannedForEncodings = 0;")
    L.append("\t\t\tknownRegions = (")
    L.append("\t\t\t\ten,")
    L.append("\t\t\t\tBase,")
    L.append("\t\t\t\t\"zh-Hans\",")
    L.append("\t\t\t);")
    L.append("\t\t\tmainGroup = %s;" % main_group_id)
    L.append("\t\t\tproductRefGroup = %s /* Products */;" % products_group_id)
    L.append("\t\t\tprojectDirPath = \"\";")
    L.append("\t\t\tprojectRoot = \"\";")
    L.append("\t\t\ttargets = (")
    L.append("\t\t\t\t%s /* %s */," % (target_id, PROJECT_NAME))
    L.append("\t\t\t);")
    L.append("\t\t};")
    L.append("/* End PBXProject section */")
    L.append("")
    L.append("/* Begin PBXResourcesBuildPhase section */")
    L.append("\t\t%s /* Resources */ = {" % resources_phase)
    L.append("\t\t\tisa = PBXResourcesBuildPhase;")
    L.append("\t\t\tbuildActionMask = 2147483647;")
    L.append("\t\t\tfiles = (")
    for rel in resources:
        L.append("\t\t\t\t%s /* %s in Resources */," % (build_files[rel], os.path.basename(rel)))
    L.append("\t\t\t);")
    L.append("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    L.append("\t\t};")
    L.append("/* End PBXResourcesBuildPhase section */")
    L.append("")
    L.append("/* Begin PBXSourcesBuildPhase section */")
    L.append("\t\t%s /* Sources */ = {" % sources_phase)
    L.append("\t\t\tisa = PBXSourcesBuildPhase;")
    L.append("\t\t\tbuildActionMask = 2147483647;")
    L.append("\t\t\tfiles = (")
    for rel in sources:
        L.append("\t\t\t\t%s /* %s in Sources */," % (build_files[rel], os.path.basename(rel)))
    L.append("\t\t\t);")
    L.append("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    L.append("\t\t};")
    L.append("/* End PBXSourcesBuildPhase section */")
    L.append("")
    L.append("/* Begin XCBuildConfiguration section */")
    for name, extra in (("Debug", DEBUG_ONLY), ("Release", RELEASE_ONLY)):
        L.append("\t\t%s /* %s */ = {" % (uid("projectconfig:" + name), name))
        L.append("\t\t\tisa = XCBuildConfiguration;")
        L.append("\t\t\tbuildSettings = {")
        L.append(PROJECT_SETTINGS_COMMON.rstrip("\n"))
        L.append(extra.rstrip("\n"))
        L.append("\t\t\t};")
        L.append("\t\t\tname = %s;" % name)
        L.append("\t\t};")
    for name in ("Debug", "Release"):
        L.append("\t\t%s /* %s */ = {" % (uid("targetconfig:" + name), name))
        L.append("\t\t\tisa = XCBuildConfiguration;")
        L.append("\t\t\tbuildSettings = {")
        L.append(TARGET_SETTINGS.rstrip("\n"))
        L.append("\t\t\t};")
        L.append("\t\t\tname = %s;" % name)
        L.append("\t\t};")
    L.append("/* End XCBuildConfiguration section */")
    L.append("")
    L.append("/* Begin XCConfigurationList section */")
    L.append("\t\t%s /* Build configuration list for PBXProject \"%s\" */ = {" % (project_config_list, PROJECT_NAME))
    L.append("\t\t\tisa = XCConfigurationList;")
    L.append("\t\t\tbuildConfigurations = (")
    L.append("\t\t\t\t%s /* Debug */," % uid("projectconfig:Debug"))
    L.append("\t\t\t\t%s /* Release */," % uid("projectconfig:Release"))
    L.append("\t\t\t);")
    L.append("\t\t\tdefaultConfigurationIsVisible = 0;")
    L.append("\t\t\tdefaultConfigurationName = Release;")
    L.append("\t\t};")
    L.append("\t\t%s /* Build configuration list for PBXNativeTarget \"%s\" */ = {" % (target_config_list, PROJECT_NAME))
    L.append("\t\t\tisa = XCConfigurationList;")
    L.append("\t\t\tbuildConfigurations = (")
    L.append("\t\t\t\t%s /* Debug */," % uid("targetconfig:Debug"))
    L.append("\t\t\t\t%s /* Release */," % uid("targetconfig:Release"))
    L.append("\t\t\t);")
    L.append("\t\t\tdefaultConfigurationIsVisible = 0;")
    L.append("\t\t\tdefaultConfigurationName = Release;")
    L.append("\t\t};")
    L.append("/* End XCConfigurationList section */")
    L.append("\t};")
    L.append("\trootObject = %s /* Project object */;" % project_id)
    L.append("}")
    pbxproj = "\n".join(L) + "\n"

    proj_dir = os.path.join(IOS_DIR, PROJECT_NAME + ".xcodeproj")
    schemes_dir = os.path.join(proj_dir, "xcshareddata", "xcschemes")
    if os.path.isdir(proj_dir):
        shutil.rmtree(proj_dir)
    os.makedirs(schemes_dir, exist_ok=True)

    with open(os.path.join(proj_dir, "project.pbxproj"), "w", encoding="utf-8") as f:
        f.write(pbxproj)

    scheme = SCHEME_TEMPLATE.replace("{TARGET}", target_id).replace("{APP}", PROJECT_NAME)
    with open(os.path.join(schemes_dir, PROJECT_NAME + ".xcscheme"), "w", encoding="utf-8") as f:
        f.write(scheme)

    print("生成完成：%s" % os.path.join(proj_dir, "project.pbxproj"))
    print("  Swift 源文件：%d" % len(sources))
    print("  资源文件：%d" % len(resources))
    print("  scheme：%s" % os.path.join(schemes_dir, PROJECT_NAME + ".xcscheme"))
    return target_id


if __name__ == "__main__":
    generate()
