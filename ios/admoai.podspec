#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
#
Pod::Spec.new do |s|
  s.name             = 'admoai'
  s.version          = '0.11.0'
  s.summary          = 'AdMoai Flutter SDK native code: device signals and the Lead Generation secure form view.'
  s.description      = <<-DESC
Native platform channels for the AdMoai Flutter SDK: coarse device category and the Lead Generation secure form view.
                       DESC
  s.homepage         = 'https://admoai.com'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'AdMoai' => 'support@admoai.com' }
  s.source           = { :path => '.' }
  s.source_files = 'admoai/Sources/admoai/**/*.swift'
  s.dependency 'Flutter'
  # The Lead Generation form needs iOS 14 (WKWebView callAsyncJavaScript and content worlds).
  s.platform = :ios, '14.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'
end
