#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint foreground_task_everywhere.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'foreground_task_everywhere'
  s.version          = '0.3.0-dev.1'
  s.summary          = 'iOS support of foreground_task_everywhere.'
  s.description      = <<-DESC
Runs a foreground_task_everywhere TaskHandler on iOS, with background app refresh.
                       DESC
  s.homepage         = 'https://github.com/developerashkan/foreground_task_everywhere'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Ashkan Bahmani' => 'https://github.com/developerashkan', 'Dev-hwang' => 'https://github.com/Dev-hwang' }
  s.source           = { :path => '.' }
  s.source_files = 'foreground_task_everywhere/Sources/foreground_task_everywhere/**/*.swift', 'foreground_task_everywhere/Classes/**/*.{h,m}'
  s.dependency 'Flutter'
  s.platform = :ios, '13.0'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'
end
