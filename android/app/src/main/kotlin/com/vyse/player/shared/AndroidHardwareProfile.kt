package com.vyse.player.shared

import android.os.Build

/**
 * Read-only Android SoC profile for diagnostics and safe capability-aware policy.
 *
 * GPU family is intentionally an inference from the SoC vendor; Android does not expose
 * a reliable GPU model through Build. Exact decoder capabilities remain MediaCodec's
 * responsibility and must not be overridden by this heuristic.
 */
internal object AndroidHardwareProfile {
  data class Snapshot(
    val manufacturer: String,
    val brand: String,
    val model: String,
    val hardware: String,
    val socManufacturer: String,
    val socModel: String,
    val chipsetFamily: String,
    val gpuFamily: String
  ) {
    fun asMap(): Map<String, String> = mapOf(
      "manufacturer" to manufacturer,
      "brand" to brand,
      "model" to model,
      "hardware" to hardware,
      "socManufacturer" to socManufacturer,
      "socModel" to socModel,
      "chipsetFamily" to chipsetFamily,
      "gpuFamily" to gpuFamily
    )
  }

  fun read(): Snapshot {
    val manufacturer = Build.MANUFACTURER.orEmpty()
    val brand = Build.BRAND.orEmpty()
    val model = Build.MODEL.orEmpty()
    val hardware = Build.HARDWARE.orEmpty()
    val socManufacturer = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
      Build.SOC_MANUFACTURER.orEmpty()
    } else ""
    val socModel = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
      Build.SOC_MODEL.orEmpty()
    } else ""

    val vendor = listOf(socManufacturer, manufacturer, hardware, socModel)
      .joinToString(" ").lowercase()
    val chipsetFamily = when {
      vendor.contains("qualcomm") || vendor.contains("qcom") || vendor.contains("snapdragon") -> "Qualcomm Snapdragon"
      vendor.contains("mediatek") || vendor.contains("mtk") || vendor.contains("dimensity") -> "MediaTek Dimensity/MTK"
      vendor.contains("samsung") || vendor.contains("exynos") -> "Samsung Exynos"
      vendor.contains("google") || socModel.startsWith("Tensor", ignoreCase = true) || socModel.startsWith("GS", ignoreCase = true) -> "Google Tensor"
      vendor.contains("unisoc") || vendor.contains("spreadtrum") -> "UNISOC"
      vendor.contains("huawei") || vendor.contains("hisilicon") || vendor.contains("kirin") -> "HiSilicon Kirin"
      else -> "Other/Unknown"
    }
    val gpuFamily = when (chipsetFamily) {
      "Qualcomm Snapdragon" -> "Adreno (family inference; exact model not exposed)"
      "MediaTek Dimensity/MTK" -> "Mali/Immortalis (family inference; exact model not exposed)"
      "Samsung Exynos", "Google Tensor", "HiSilicon Kirin" -> "Mali (family inference; exact model not exposed)"
      else -> "Unknown (exact renderer not exposed by Build)"
    }

    return Snapshot(manufacturer, brand, model, hardware, socManufacturer, socModel, chipsetFamily, gpuFamily)
  }
}
