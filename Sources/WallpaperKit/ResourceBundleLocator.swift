import Foundation

/// 统一资源包定位器：兼容 `swift test`（SwiftPM `.build` 资源包）、`.app`（包根或 `Contents/Resources`）以及沙盒 `.saver`（插件自身 `Contents/Resources`）。
public enum ResourceBundleLocator {
    public static func locate(
        bundleName: String,
        anchorClass: AnyClass,
        probeResource: (name: String, ext: String),
        spmFallback: @autoclosure () -> Bundle? = nil
    ) -> Bundle? {
        let classBundle = Bundle(for: anchorClass)

        // 1. 优先检查 anchorClass 所在 bundle 自身（SolarSaver.saver 把贴图拍平在 Contents/Resources/）
        if classBundle.url(forResource: probeResource.name, withExtension: probeResource.ext) != nil {
            return classBundle
        }

        // 2. 检查 anchorClass bundle 内嵌或同级的 <bundleName>.bundle
        let candidatePaths: [URL?] = [
            classBundle.resourceURL?.appendingPathComponent("\(bundleName).bundle"),
            classBundle.bundleURL.appendingPathComponent("\(bundleName).bundle"),
            Bundle.main.bundleURL.appendingPathComponent("\(bundleName).bundle"),
            Bundle.main.resourceURL?.appendingPathComponent("\(bundleName).bundle"),
        ]
        for urlOpt in candidatePaths {
            if let url = urlOpt, let b = Bundle(url: url),
               b.url(forResource: probeResource.name, withExtension: probeResource.ext) != nil {
                return b
            }
        }

        // 3. SwiftPM 开发/测试环境 fallback
        return spmFallback()
    }
}
