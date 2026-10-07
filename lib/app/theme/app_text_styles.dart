import 'package:flutter/material.dart';
import 'app_colors.dart';

abstract final class AppTextStyles {
  static const _family = 'Inter';

  static TextStyle display({Color? color}) => TextStyle(
        fontFamily: _family,
        fontSize: 32,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.5,
        color: color ?? AppColors.ink,
        height: 1.15,
      );

  static TextStyle pageTitle({Color? color}) => TextStyle(
        fontFamily: _family,
        fontSize: 22,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.3,
        color: color ?? AppColors.ink,
      );

  static TextStyle sectionTitle({Color? color}) => const TextStyle(
        fontFamily: _family,
        fontSize: 17,
        fontWeight: FontWeight.w700,
        color: AppColors.ink,
      );

  static TextStyle cardTitle({Color? color}) => TextStyle(
        fontFamily: _family,
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: color ?? AppColors.ink,
      );

  static TextStyle body({Color? color}) => TextStyle(
        fontFamily: _family,
        fontSize: 14,
        fontWeight: FontWeight.w400,
        height: 1.45,
        color: color ?? AppColors.ink,
      );

  static TextStyle secondary({Color? color}) => const TextStyle(
        fontFamily: _family,
        fontSize: 13,
        fontWeight: FontWeight.w400,
        height: 1.4,
        color: AppColors.secondaryText,
      );

  static TextStyle caption({Color? color}) => const TextStyle(
        fontFamily: _family,
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: AppColors.caption,
      );

  static TextStyle button({Color? color}) => TextStyle(
        fontFamily: _family,
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: color ?? Colors.white,
      );

  /// Strong hierarchy for financial numbers.
  static TextStyle moneyLarge({Color? color}) => TextStyle(
        fontFamily: _family,
        fontSize: 34,
        fontWeight: FontWeight.w800,
        letterSpacing: -1.0,
        color: color ?? AppColors.ink,
      );

  static TextStyle moneyMedium({Color? color}) => TextStyle(
        fontFamily: _family,
        fontSize: 22,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.5,
        color: color ?? AppColors.ink,
      );
}
