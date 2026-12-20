#import <Preferences/PSSpecifier.h>
#import <Preferences/PSTableCell.h>
#import "YSShared.h"

// Slider that snaps to configured percentage steps and shows its value as "NN%".
@interface YSPercentSliderCell : PSTableCell
@end

@implementation YSPercentSliderCell {
    UISlider *_slider;
    UILabel *_valueLabel;
    float _step;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier specifier:(PSSpecifier *)specifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier specifier:specifier];
    if (!self) {
        return nil;
    }
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    _step = YS_PERCENT_STEP;

    _slider = [[UISlider alloc] init];
    _slider.minimumValue = 0.0f;
    _slider.maximumValue = 100.0f;
    _slider.translatesAutoresizingMaskIntoConstraints = NO;
    [_slider addTarget:self action:@selector(sliderChanged) forControlEvents:UIControlEventValueChanged];
    [_slider addTarget:self
                action:@selector(sliderFinished)
      forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];

    _valueLabel = [[UILabel alloc] init];
    _valueLabel.font = [UIFont monospacedDigitSystemFontOfSize:15.0 weight:UIFontWeightRegular];
    _valueLabel.textColor = UIColor.secondaryLabelColor;
    _valueLabel.textAlignment = NSTextAlignmentRight;
    _valueLabel.translatesAutoresizingMaskIntoConstraints = NO;

    [self.contentView addSubview:_slider];
    [self.contentView addSubview:_valueLabel];
    UILayoutGuide *margins = self.contentView.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_slider.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
        [_slider.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
        [_valueLabel.leadingAnchor constraintEqualToAnchor:_slider.trailingAnchor constant:12.0],
        [_valueLabel.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
        [_valueLabel.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
        [_valueLabel.widthAnchor constraintEqualToConstant:48.0],
    ]];

    [self refreshCellContentsWithSpecifier:specifier];
    return self;
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
    [super refreshCellContentsWithSpecifier:specifier];

    id minProp = [specifier propertyForKey:@"min"];
    id maxProp = [specifier propertyForKey:@"max"];
    id stepProp = [specifier propertyForKey:@"step"];
    _slider.minimumValue = [minProp respondsToSelector:@selector(floatValue)] ? [minProp floatValue] : 0.0f;
    _slider.maximumValue = [maxProp respondsToSelector:@selector(floatValue)] ? [maxProp floatValue] : 100.0f;
    float step = [stepProp respondsToSelector:@selector(floatValue)] ? [stepProp floatValue] : YS_PERCENT_STEP;
    _step = step > 0.0f ? step : YS_PERCENT_STEP;

    id value = [specifier performGetter] ?: [specifier propertyForKey:@"default"];
    float raw = [value respondsToSelector:@selector(floatValue)] ? [value floatValue] : YS_DEFAULT_ADJACENCY_TOLERANCE;
    _slider.value = fminf(fmaxf(raw, _slider.minimumValue), _slider.maximumValue);
    [self updateLabel];
}

- (float)snappedValue {
    float snapped = roundf(_slider.value / _step) * _step;
    return fminf(fmaxf(snapped, _slider.minimumValue), _slider.maximumValue);
}

- (void)updateLabel {
    _valueLabel.text = [NSString stringWithFormat:@"%.0f%%", [self snappedValue]];
}

- (void)sliderChanged {
    [self updateLabel];
}

- (void)sliderFinished {
    _slider.value = [self snappedValue];
    [self.specifier performSetterWithValue:@(_slider.value)];
    [self updateLabel];
}

@end
