from pathlib import Path
root=Path(__file__).parent
bundle_id='io.github.mani1261790.TensakuNote'
files=sorted((root/'Sources').glob('*.swift'))
ids=lambda n:f'{n:024X}'
objects=[]
def add(n,text): objects.append(f'{ids(n)} = {{ {text} }};')
for i,p in enumerate(files):
 add(100+i,f'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {p.name}; sourceTree = "<group>";')
 add(200+i,f'isa = PBXBuildFile; fileRef = {ids(100+i)};')
add(1,f'isa = PBXProject; attributes = {{ LastUpgradeCheck = 1600; }}; buildConfigurationList = {ids(10)}; compatibilityVersion = "Xcode 14.0"; developmentRegion = ja; knownRegions = (en,ja,Base); mainGroup = {ids(2)}; productRefGroup = {ids(4)}; projectDirPath = ""; projectRoot = ""; targets = ({ids(5)},{ids(400)},{ids(600)});')
add(2,f'isa = PBXGroup; children = ({ids(3)},{ids(4)},{ids(300)},{ids(302)},{ids(306)},{ids(602)}); sourceTree = "<group>";')
add(3,f'isa = PBXGroup; children = ({",".join(ids(100+i) for i in range(len(files)))}); path = Sources; sourceTree = "<group>";')
add(4,f'isa = PBXGroup; children = ({ids(6)},{ids(401)},{ids(601)}); name = Products; sourceTree = "<group>";')
add(5,f'isa = PBXNativeTarget; buildConfigurationList = {ids(11)}; buildPhases = ({ids(7)},{ids(8)},{ids(9)},{ids(305)}); buildRules = (); dependencies = (); name = TensakuNote; productName = TensakuNote; productReference = {ids(6)}; productType = "com.apple.product-type.application";')
add(6,'isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = TensakuNote.app; sourceTree = BUILT_PRODUCTS_DIR;')
add(7,f'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ({",".join(ids(200+i) for i in range(len(files)))}); runOnlyForDeploymentPostprocessing = 0;')
add(8,f'isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = ({ids(303)}); runOnlyForDeploymentPostprocessing = 0;')
add(9,f'isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = ({ids(301)},{ids(307)}); runOnlyForDeploymentPostprocessing = 0;')
add(300,'isa = PBXFileReference; lastKnownFileType = folder.icon; path = Resources/AppIcon.icon; sourceTree = "<group>";')
add(301,f'isa = PBXBuildFile; fileRef = {ids(300)};')
add(302,'isa = PBXFileReference; lastKnownFileType = wrapper.framework; path = Vendor/Sparkle/Sparkle.framework; sourceTree = "<group>";')
add(303,f'isa = PBXBuildFile; fileRef = {ids(302)}; platformFilter = macos;')
add(304,f'isa = PBXBuildFile; fileRef = {ids(302)}; platformFilter = macos; settings = {{ ATTRIBUTES = (RemoveHeadersOnCopy); }};')
add(305,f'isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = ""; dstSubfolderSpec = 10; files = ({ids(304)}); name = "Embed Frameworks"; runOnlyForDeploymentPostprocessing = 0;')
add(306,'isa = PBXFileReference; lastKnownFileType = text; path = Resources/ThirdPartyNotices.txt; sourceTree = "<group>";')
add(307,f'isa = PBXBuildFile; fileRef = {ids(306)}; platformFilter = macos;')
for n,confs in [(10,(12,13)),(11,(14,15))]:
 add(n,f'isa = XCConfigurationList; buildConfigurations = ({ids(confs[0])},{ids(confs[1])}); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
for n,name in [(12,'Debug'),(13,'Release')]:
 add(n,f'isa = XCBuildConfiguration; buildSettings = {{ CLANG_ENABLE_MODULES = YES; SWIFT_VERSION = 5.0; }}; name = {name};')
for n,name in [(14,'Debug'),(15,'Release')]:
 settings=f'''PRODUCT_BUNDLE_IDENTIFIER = {bundle_id}; PRODUCT_NAME = "$(TARGET_NAME)"; GENERATE_INFOPLIST_FILE = NO; INFOPLIST_FILE = Info.plist; SDKROOT = macosx; SUPPORTED_PLATFORMS = macosx; MACOSX_DEPLOYMENT_TARGET = 14.0; SWIFT_VERSION = 5.0; CODE_SIGN_STYLE = Automatic; ENABLE_APP_SANDBOX = YES; ENABLE_USER_SELECTED_FILES = readwrite; CODE_SIGN_ENTITLEMENTS = TensakuNoteMac.entitlements; ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon; "FRAMEWORK_SEARCH_PATHS[sdk=macosx*]" = "$(inherited) $(PROJECT_DIR)/Vendor/Sparkle"; LD_RUNPATH_SEARCH_PATHS = "$(inherited) @executable_path/Frameworks @executable_path/../Frameworks";'''
 # Keep the runnable product out of Spotlight when building in the source tree.
 settings+=' CONFIGURATION_BUILD_DIR = "$(CACHE_ROOT)/TensakuNote.noindex/$(PROJECT_DIR:identifier)/$(CONFIGURATION)";'
 if name=='Debug': settings+=' SWIFT_OPTIMIZATION_LEVEL = "-Onone";'
 add(n,f'isa = XCBuildConfiguration; buildSettings = {{ {settings} }}; name = {name};')

# A separate iPad target keeps the Mac updater out of both link and copy phases.
add(400,f'isa = PBXNativeTarget; buildConfigurationList = {ids(402)}; buildPhases = ({ids(405)},{ids(406)},{ids(407)}); buildRules = (); dependencies = (); name = TensakuNotePad; productName = TensakuNotePad; productReference = {ids(401)}; productType = "com.apple.product-type.application";')
add(401,'isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = TensakuNotePad.app; sourceTree = BUILT_PRODUCTS_DIR;')
add(402,f'isa = XCConfigurationList; buildConfigurations = ({ids(403)},{ids(404)}); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
for n,name in [(403,'Debug'),(404,'Release')]:
 settings = f'PRODUCT_BUNDLE_IDENTIFIER = {bundle_id}; PRODUCT_NAME = "$(TARGET_NAME)"; GENERATE_INFOPLIST_FILE = NO; INFOPLIST_FILE = Info-iPad.plist; SDKROOT = iphoneos; SUPPORTED_PLATFORMS = "iphoneos iphonesimulator"; SUPPORTS_MACCATALYST = NO; IPHONEOS_DEPLOYMENT_TARGET = 17.0; TARGETED_DEVICE_FAMILY = 2; CODE_SIGN_STYLE = Automatic; ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon; LD_RUNPATH_SEARCH_PATHS = "$(inherited) @executable_path/Frameworks";'
 if name=='Debug': settings+=' SWIFT_OPTIMIZATION_LEVEL = "-Onone";'
 add(n,f'isa = XCBuildConfiguration; buildSettings = {{ {settings} }}; name = {name};')
ipad_files=[]
for i,p in enumerate(files):
 if p.name == 'AppUpdates.swift': continue
 add(500+i,f'isa = PBXBuildFile; fileRef = {ids(100+i)};')
 ipad_files.append(ids(500+i))
add(405,f'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ({",".join(ipad_files)}); runOnlyForDeploymentPostprocessing = 0;')
add(406,'isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;')
add(407,f'isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = ({ids(408)}); runOnlyForDeploymentPostprocessing = 0;')
add(408,f'isa = PBXBuildFile; fileRef = {ids(300)};')

# XCTest runs against a synthetic page on the simulator only.
add(600,f'isa = PBXNativeTarget; buildConfigurationList = {ids(605)}; buildPhases = ({ids(604)}); buildRules = (); dependencies = ({ids(608)}); name = TensakuNotePadUITests; productName = TensakuNotePadUITests; productReference = {ids(601)}; productType = "com.apple.product-type.bundle.ui-testing";')
add(601,'isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = TensakuNotePadUITests.xctest; sourceTree = BUILT_PRODUCTS_DIR;')
add(602,'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = Tests/PadInteractions.swift; sourceTree = "<group>";')
add(603,f'isa = PBXBuildFile; fileRef = {ids(602)};')
add(604,f'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ({ids(603)}); runOnlyForDeploymentPostprocessing = 0;')
add(605,f'isa = XCConfigurationList; buildConfigurations = ({ids(606)},{ids(607)}); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
for n,name in [(606,'Debug'),(607,'Release')]:
 settings=f'PRODUCT_BUNDLE_IDENTIFIER = {bundle_id}.UITests; PRODUCT_NAME = "$(TARGET_NAME)"; GENERATE_INFOPLIST_FILE = YES; SDKROOT = iphoneos; SUPPORTED_PLATFORMS = "iphoneos iphonesimulator"; IPHONEOS_DEPLOYMENT_TARGET = 17.0; TARGETED_DEVICE_FAMILY = 2; TEST_TARGET_NAME = TensakuNotePad;'
 add(n,f'isa = XCBuildConfiguration; buildSettings = {{ {settings} }}; name = {name};')
add(608,f'isa = PBXTargetDependency; target = {ids(400)}; targetProxy = {ids(609)};')
add(609,f'isa = PBXContainerItemProxy; containerPortal = {ids(1)}; proxyType = 1; remoteGlobalIDString = {ids(400)}; remoteInfo = TensakuNotePad;')
(root/'TensakuNote.xcodeproj'/'project.pbxproj').write_text('// !$*UTF8*$!\n{ archiveVersion = 1; classes = {}; objectVersion = 56; objects = {\n'+'\n'.join(objects)+f'\n}}; rootObject = {ids(1)}; }}\n')
