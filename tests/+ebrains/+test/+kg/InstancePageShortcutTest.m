classdef InstancePageShortcutTest < matlab.unittest.TestCase
    % InstancePageShortcutTest - Unit tests for ebrains.kg.edit and ebrains.kg.view
    %
    %   Both functions call ebrains.kg.viewInstanceOnline with a fixed View,
    %   so the tests check only which page each one opens. The handling of
    %   the target is covered by ViewInstanceOnlineTest. The Opener option
    %   stands in for WEB, so no browser is opened.

    properties (Constant)
        Uuid = "08ab00ea-3e19-4300-9d9f-c0ef0ec8e445"
    end

    properties
        OpenedURL (1,:) string
    end

    methods (TestMethodSetup)
        function clearOpenedURL(testCase)
            testCase.OpenedURL = string.empty(1, 0);
        end
    end

    methods (Test)
        function testEditOpensEditorUrl(testCase)
            ebrains.kg.edit(testCase.Uuid, Opener=testCase.makeOpener());

            expected = ebrains.common.constant.KgInstanceEditorURL() + testCase.Uuid;
            testCase.verifyEqual(testCase.OpenedURL, expected);
        end

        function testViewOpensSearchUrl(testCase)
            ebrains.kg.view(testCase.Uuid, Opener=testCase.makeOpener());

            expected = ebrains.common.constant.KgInstanceViewURL() + testCase.Uuid;
            testCase.verifyEqual(testCase.OpenedURL, expected);
        end
    end

    methods (Access = private)
        function opener = makeOpener(testCase)
        % makeOpener - Stand-in for WEB that records the address it is given
            opener = @(url) recordURL(testCase, url);
        end
    end
end

function recordURL(testCase, url)
    testCase.OpenedURL(end+1) = url;
end
