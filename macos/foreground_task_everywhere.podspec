#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint foreground_task_everywhere.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'foreground_task_everywhere'
  s.version          = '0.1.0'
  s.summary          = 'macOS support for flutter_foreground_task.'
  s.description      = <<-DESC
Keeps a flutter_foreground_task TaskHandler running with a menu bar item, close-to-hide and App Nap prevention.
                       DESC
  s.homepage         = 'https://github.com/developerashkan/foreground_task_everywhere'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Ashkan Bahmani' => 'https://github.com/developerashkan' }

  s.source           = { :path => '.' }
  s.source_files = 'foreground_task_everywhere/Sources/foreground_task_everywhere/**/*'

  # If your plugin requires a privacy manifest, for example if it collects user
  # data, update the PrivacyInfo.xcprivacy file to describe your plugin's
  # privacy impact, and then uncomment this line. For more information,
  # see https://developer.apple.com/documentation/bundleresources/privacy_manifest_files
  # s.resource_bundles = {'foreground_task_everywhere_privacy' => ['foreground_task_everywhere/Sources/foreground_task_everywhere/PrivacyInfo.xcprivacy']}

  s.dependency 'FlutterMacOS'

  s.platform = :osx, '10.15'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
  s.swift_version = '5.0'
end
